#include "timetable.hpp"

#include <algorithm>
#include <cstdint>
#include <functional>
#include <limits>
#include <vector>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <tuple>
#include <utility>

namespace {

using timetable::Json;

void check(bool expected, const std::string& failure) {
    if (!expected) throw std::runtime_error(failure);
}

Json fixture() {
    return Json::parse(R"json({
        "slots":[
            {"id":"a","day":1,"start":"08:00","end":"09:30"},
            {"id":"b","day":1,"start":"10:00","end":"11:30"},
            {"id":"c","day":1,"start":"12:00","end":"13:30"},
            {"id":"d","day":2,"start":"08:00","end":"09:30"},
            {"id":"e","day":2,"start":"10:00","end":"11:30"}
        ],
        "groups":[{"id":"g1","name":"G1","size":12},{"id":"g2","name":"G2","size":17}],
        "teachers":[
            {"id":"t1","name":"T1","login":"t1","availableSlots":null},
            {"id":"t2","name":"T2","login":"t2","availableSlots":null}
        ],
        "rooms":[
            {"id":"r1","name":"R1","capacity":28,"type":"lab","availableSlots":null},
            {"id":"r2","name":"R2","capacity":29,"type":"lab","availableSlots":null},
            {"id":"r3","name":"R3","capacity":60,"type":"lecture","availableSlots":null}
        ],
        "courses":[],
        "rules":{"groupMaxPerDay":0,"teacherMaxPerDay":0,"groupGapWeight":0,
                 "teacherGapWeight":0,"balanceWeight":0,"lateWeight":0}
    })json");
}

Json course(const std::string& id, const std::string& teacher, Json groups,
            const std::string& room_type = "", int sessions = 1, int max_per_day = 0) {
    return {{"id", id}, {"name", id}, {"teacherId", teacher}, {"groupIds", std::move(groups)},
            {"roomType", room_type}, {"sessions", sessions}, {"maxPerDay", max_per_day}};
}

Json run(const Json& catalog, int variants = 1, double seconds = 4.0) {
    return timetable::solve(timetable::validate_catalog(catalog), variants, seconds);
}

const Json& find(const Json& rows, const std::string& id) {
    const auto it = std::find_if(rows.begin(), rows.end(),
        [&](const auto& row) { return row.at("id") == id; });
    check(it != rows.end(), "unknown result id " + id);
    return *it;
}

void verify(const Json& catalog, const Json& result) {
    std::set<std::set<std::pair<std::string, std::string>>> patterns;
    std::int64_t previous_score = -1;
    for (const auto& variant : result.at("variants")) {
        std::set<std::pair<std::string, std::string>> rooms, teachers, groups, pattern;
        std::map<std::string, int> sessions;
        std::map<std::tuple<std::string, std::string, int>, int> daily_counts;
        std::map<std::tuple<std::string, std::string, int>, std::set<int>> occupied;
        std::map<std::tuple<std::string, std::string, int>, std::map<int, std::string>> lesson_buildings;
        std::map<std::string, int> slot_positions;
        std::map<int, int> next_slot;
        for (const auto& slot : catalog.at("slots")) {
            slot_positions[slot.at("id").get<std::string>()] = next_slot[slot.at("day").get<int>()]++;
        }
        const auto& rules = catalog.at("rules");
        std::int64_t score = 0;
        for (const auto& entry : variant.at("entries")) {
            const auto course_id = entry.at("courseId").get<std::string>();
            const auto slot_id = entry.at("slotId").get<std::string>();
            const auto room_id = entry.at("roomId").get<std::string>();
            const auto& session = find(catalog.at("courses"), course_id);
            const auto& room = find(catalog.at("rooms"), room_id);
            const auto teacher_id = session.at("teacherId").get<std::string>();
            const auto& teacher = find(catalog.at("teachers"), teacher_id);
            const auto day = find(catalog.at("slots"), slot_id).at("day").get<int>();
            const auto position = slot_positions.at(slot_id);
            check(pattern.emplace(course_id, slot_id).second, "duplicate course in one slot");
            check(rooms.emplace(room_id, slot_id).second, "room collision");
            check(teachers.emplace(teacher_id, slot_id).second, "teacher collision");

            int students = 0;
            for (const auto& id : session.at("groupIds")) {
                const auto group_id = id.get<std::string>();
                students += find(catalog.at("groups"), group_id).at("size").get<int>();
                check(groups.emplace(group_id, slot_id).second, "group collision");
                const auto daily = ++daily_counts[{"group", group_id, day}];
                const auto limit = rules.at("groupMaxPerDay").get<int>();
                check(limit == 0 || daily <= limit, "group day limit violated");
                occupied[{"group", group_id, day}].insert(position);
                lesson_buildings[{"group", group_id, day}][position] = room.value("building", std::string{});
            }
            check(students <= room.at("capacity").get<int>(), "room too small");
            check(session.at("roomType") == "" || session.at("roomType") == room.at("type"),
                  "wrong room type");
            for (const auto* resource : {&teacher, &room}) {
                const auto& availability = resource->at("availableSlots");
                check(availability.is_null() ||
                      std::find(availability.begin(), availability.end(), Json(slot_id)) != availability.end(),
                      "resource unavailable");
            }
            const auto course_daily = ++daily_counts[{"course", course_id, day}];
            const auto teacher_daily = ++daily_counts[{"teacher", teacher_id, day}];
            const auto course_limit = session.at("maxPerDay").get<int>();
            const auto teacher_limit = rules.at("teacherMaxPerDay").get<int>();
            check(course_limit == 0 || course_daily <= course_limit, "course day limit violated");
            check(teacher_limit == 0 || teacher_daily <= teacher_limit, "teacher day limit violated");
            occupied[{"teacher", teacher_id, day}].insert(position);
            lesson_buildings[{"teacher", teacher_id, day}][position] = room.value("building", std::string{});
            ++sessions[course_id];
            score += position * rules.at("lateWeight").get<int>();
        }
        for (const auto& [resource, positions] : occupied) {
            const auto n = static_cast<int>(positions.size());
            const auto gap = *positions.rbegin() - *positions.begin() + 1 - n;
            const auto gap_weight = std::get<0>(resource) == "group" ? "groupGapWeight" : "teacherGapWeight";
            score += gap * rules.at(gap_weight).get<int>();
            score += n * (n - 1) / 2 * rules.at("balanceWeight").get<int>();
        }
        for (const auto& [resource, lessons] : lesson_buildings) {
            std::string previous;
            for (const auto& [position, building] : lessons) {
                if (!previous.empty() && !building.empty() && previous != building) {
                    score += rules.value("buildingChangeWeight", 0);
                }
                previous = building;
            }
        }
        for (const auto& row : catalog.at("courses")) {
            check(sessions[row.at("id").get<std::string>()] == row.at("sessions").get<int>(),
                  "incorrect course load");
        }
        check(patterns.insert(std::move(pattern)).second, "duplicate timetable with different rooms");
        check(variant.at("score") == score,
              "reported score differs from entries (expected " + std::to_string(score) + "): " + variant.dump());
        check(score >= previous_score, "variants are not sorted");
        check(variant.at("bound").get<double>() <= static_cast<double>(score), "invalid score lower bound");
        check(!variant.at("optimal").get<bool>() || variant.at("bound") == score, "invalid optimality claim");
        previous_score = score;
    }
}

void availability_capacity_and_type() {
    auto data = fixture();
    data["teachers"][0]["availableSlots"] = {"b"};
    data["rooms"][1]["availableSlots"] = {"b", "d"};
    data["courses"] = Json::array({course("lecture", "t1", {"g1", "g2"}, "lab")});

    const auto result = run(data, 3);
    check(result.at("status") == "optimal", "forced placement should be optimal");
    check(result.at("variants").size() == 1, "only one time pattern should exist");
    check(result["variants"][0]["entries"][0] == Json{{"courseId","lecture"},{"slotId","b"},{"roomId","r2"}},
          "capacity, availability or room type ignored");
    verify(data, result);

    data["rooms"][1]["availableSlots"] = {"d"};
    check(run(data).at("status") == "infeasible", "teacher and room have no shared time");
    data["rooms"][1]["availableSlots"] = nullptr;
    data["teachers"][0]["availableSlots"] = Json::array();
    check(run(data).at("status") == "infeasible", "empty teacher availability should forbid all slots");
}

void known_objective() {
    auto data = fixture();
    data["rooms"][0]["availableSlots"] = {"a"};
    data["rooms"][2]["availableSlots"] = {"c"};
    data["rooms"][1]["availableSlots"] = Json::array();
    data["courses"] = Json::array({course("lab", "t1", {"g1"}, "lab"),
                       course("lecture", "t1", {"g1"}, "lecture")});
    data["rules"]["groupGapWeight"] = 5;
    data["rules"]["teacherGapWeight"] = 7;
    data["rules"]["balanceWeight"] = 3;
    data["rules"]["lateWeight"] = 1;

    const auto result = run(data);
    check(result.at("status") == "optimal", "forced objective not solved");
    verify(data, result);
    check(result["variants"][0]["score"] == 20, "gap, balance, or late penalties are incorrect");

    for (const auto* limit : {"groupMaxPerDay", "teacherMaxPerDay"}) {
        data["rules"][limit] = 1;
        check(run(data).at("status") == "infeasible", std::string(limit) + " ignored");
        data["rules"][limit] = 0;
    }
}

void ranked_alternatives_and_daily_spread() {
    auto data = fixture();
    data["courses"] = Json::array({course("a1", "t1", {"g1"}, "", 2)});
    data["rules"]["lateWeight"] = 1;
    data["rules"]["balanceWeight"] = 10;
    const auto result = run(data, 4);
    check(result.at("status") == "optimal" && result.at("variants").size() == 4,
          "expected four time-distinct variants");
    verify(data, result);
    const std::int64_t expected[]{0, 1, 1, 2};
    for (std::size_t i = 0; i < 4; ++i) {
        check(result["variants"][i]["optimal"] == true && result["variants"][i]["score"] == expected[i],
              "incorrect rank in the known top four alternatives");
    }

    data["slots"].erase(data["slots"].begin() + 3, data["slots"].end());
    data["courses"][0]["maxPerDay"] = 1;
    check(run(data).at("status") == "infeasible", "course-specific day limit ignored");
}

void room_conflict_and_room_symmetry() {
    auto data = fixture();
    data["slots"].erase(data["slots"].begin() + 2, data["slots"].end());
    data["teachers"][0]["availableSlots"] = {"a"};
    data["teachers"][1]["availableSlots"] = {"a"};
    data["rooms"].erase(data["rooms"].begin() + 1, data["rooms"].end());
    data["courses"] = Json::array({course("a1", "t1", {"g1"}), course("b1", "t2", {"g2"})});

    const auto conflict = run(data);
    check(conflict.at("status") == "infeasible" && conflict.at("variants").empty(),
          "room conflict should be proved infeasible");
    check(std::any_of(conflict["diagnostics"].begin(), conflict["diagnostics"].end(), [](const auto& row) {
        return row.template get<std::string>().find("Аудитории, понедельник 08:00") != std::string::npos;
    }), "room conflict was not diagnosed");

    data["rooms"].push_back({{"id","r2"},{"name","R2"},{"capacity",29},
                            {"type","lab"},{"availableSlots",{"a"}}});
    const auto feasible = run(data, 3);
    check(feasible.at("status") == "optimal" && feasible.at("variants").size() == 1,
          "equivalent room permutations were counted as alternate schedules");
    verify(data, feasible);
}

void building_changes_across_gaps() {
    auto data = fixture();
    data["rooms"][0]["availableSlots"] = {"a"};
    data["rooms"][0]["capacity"] = 60;
    data["rooms"][0]["building"] = "A";
    data["rooms"][1]["availableSlots"] = Json::array();
    data["rooms"][2]["availableSlots"] = {"c"};
    data["rooms"][2]["building"] = "B";
    data["courses"] = Json::array({
        course("lab", "t1", {"g1", "g2"}, "lab"),
        course("lecture", "t1", {"g1", "g2"}, "lecture")});
    data["rules"]["buildingChangeWeight"] = 7;
    data["rules"]["groupGapWeight"] = 2;
    data["rules"]["teacherGapWeight"] = 3;

    auto result = run(data, 3);
    verify(data, result);
    check(result.at("status") == "optimal" && result["variants"][0]["score"] == 28,
          "building changes across a free period must count once per group and teacher");

    data["rooms"][2]["building"] = "";
    result = run(data);
    verify(data, result);
    check(result["variants"][0]["score"] == 7, "unspecified destination must not add a change penalty");

    data["rooms"][0]["building"] = "";
    data["rooms"][2]["building"] = "B";
    result = run(data);
    verify(data, result);
    check(result["variants"][0]["score"] == 7, "unspecified departure must not add a change penalty");

    data["rooms"][0]["building"] = "A";
    data["rooms"][2]["availableSlots"] = {"d"};
    result = run(data);
    verify(data, result);
    check(result["variants"][0]["score"] == 0, "building changes must reset on the next day");
}

void unspecified_lesson_resets_building() {
    auto data = fixture();
    data["rooms"][0]["availableSlots"] = {"a"};
    data["rooms"][0]["building"] = "A";
    data["rooms"][1]["availableSlots"] = {"b"};
    data["rooms"][1]["type"] = "seminar";
    data["rooms"][1]["building"] = "";
    data["rooms"][2]["availableSlots"] = {"c"};
    data["rooms"][2]["building"] = "B";
    data["courses"] = Json::array({
        course("lab", "t1", {"g1"}, "lab"),
        course("seminar", "t1", {"g1"}, "seminar"),
        course("lecture", "t1", {"g1"}, "lecture")});
    data["rules"]["buildingChangeWeight"] = 9;
    auto result = run(data);
    verify(data, result);
    check(result.at("status") == "optimal" && result["variants"][0]["score"] == 0,
          "an intervening unspecified lesson must reset the preceding building");

    data["rooms"][1]["building"] = "B";
    data["rooms"][2]["building"] = "A";
    result = run(data);
    verify(data, result);
    check(result["variants"][0]["score"] == 36, "A-B-A must count two changes for group and teacher");
}

void building_assignment_and_time_optimization() {
    auto data = fixture();
    data["rooms"][0]["availableSlots"] = {"a"};
    data["rooms"][0]["building"] = "A";
    data["rooms"][1]["availableSlots"] = {"c"};
    data["rooms"][1]["type"] = "lecture";
    data["rooms"][1]["building"] = "B";
    data["rooms"][2]["availableSlots"] = {"c"};
    data["rooms"][2]["building"] = "A";
    data["courses"] = Json::array({
        course("lab", "t1", {"g1"}, "lab"), course("lecture", "t1", {"g1"}, "lecture")});
    data["rules"]["buildingChangeWeight"] = 5;
    auto result = run(data, 3);
    verify(data, result);
    check(result.at("status") == "optimal" && result.at("variants").size() == 1 &&
          result["variants"][0]["score"] == 0, "rooms must be optimized inside one time pattern");
    const auto& entries = result["variants"][0]["entries"];
    const auto lecture = std::find_if(entries.begin(), entries.end(),
        [](const auto& entry) { return entry.at("courseId") == "lecture"; });
    check(lecture != entries.end() && lecture->at("roomId") == "r3",
          "room pooling must retain distinct buildings when change penalties are enabled");

    data["rooms"][1]["availableSlots"] = {"b"};
    data["rules"]["lateWeight"] = 1;
    result = run(data, 3);
    verify(data, result);
    check(result.at("variants").size() == 2 &&
          result["variants"][0]["score"] == 2 && result["variants"][1]["score"] == 11 &&
          result["variants"][0]["optimal"] == true && result["variants"][1]["optimal"] == true,
          "building transitions must influence exact ranked time and room choices");
}

void building_backward_compatibility() {
    auto data = fixture();
    data["rooms"][0]["availableSlots"] = {"a"};
    data["rooms"][0]["building"] = "A";
    data["rooms"][1]["availableSlots"] = Json::array();
    data["rooms"][2]["availableSlots"] = {"c"};
    data["rooms"][2]["building"] = "B";
    data["courses"] = Json::array({
        course("lab", "t1", {"g1"}, "lab"), course("lecture", "t1", {"g1"}, "lecture")});

    const auto legacy = timetable::solve(data, 3, 4.0);
    verify(data, legacy);
    check(legacy.at("status") == "optimal" && legacy["variants"][0]["score"] == 0,
          "a missing building weight must preserve the legacy objective");
    data["rules"]["buildingChangeWeight"] = 0;
    const auto disabled = run(data, 3);
    verify(data, disabled);
    check(disabled["variants"][0]["score"] == legacy["variants"][0]["score"],
          "a zero building weight must preserve the legacy objective");
}
void building_ranks_match_exhaustive_search() {
    auto data = fixture();
    data["slots"].erase(data["slots"].begin() + 3, data["slots"].end());
    data["rooms"][0]["building"] = "A";
    data["rooms"][1]["building"] = "B";
    data["rooms"][2]["building"] = "";
    data["rooms"][0]["availableSlots"] = {"a", "b"};
    data["rooms"][1]["availableSlots"] = {"b", "c"};
    data["courses"] = Json::array({
        course("first", "t1", {"g1"}, "lab"),
        course("shared", "t2", {"g1", "g2"}),
        course("last", "t1", {"g2"}, "lab")});
    data["rules"]["buildingChangeWeight"] = 4;
    data["rules"]["groupGapWeight"] = 3;
    data["rules"]["teacherGapWeight"] = 2;
    data["rules"]["lateWeight"] = 1;
    const auto normalized = timetable::validate_catalog(data);
    const auto& courses = normalized.at("courses");
    const auto& slots = normalized.at("slots");
    const auto& rooms = normalized.at("rooms");
    std::vector<std::pair<std::size_t, std::size_t>> assigned;
    std::map<std::vector<std::size_t>, std::int64_t> pattern_costs;

    const std::function<void()> enumerate = [&] {
        if (assigned.size() == courses.size()) {
            std::map<std::string, std::map<std::size_t, std::string>> lessons;
            std::vector<std::size_t> pattern;
            std::int64_t score = 0;
            for (std::size_t i = 0; i < assigned.size(); ++i) {
                const auto [slot, room] = assigned[i];
                pattern.push_back(slot);
                score += slot;
                const auto building = rooms[room].value("building", std::string{});
                lessons["t:" + courses[i].at("teacherId").get<std::string>()][slot] = building;
                for (const auto& group : courses[i].at("groupIds")) {
                    lessons["g:" + group.get<std::string>()][slot] = building;
                }
            }
            for (const auto& [resource, schedule] : lessons) {
                std::string previous;
                for (const auto& [slot, building] : schedule) {
                    if (!previous.empty() && !building.empty() && previous != building) score += 4;
                    previous = building;
                }
                const auto gaps = schedule.rbegin()->first - schedule.begin()->first + 1 - schedule.size();
                score += gaps * (resource.starts_with("g:") ? 3 : 2);
            }
            const auto [it, added] = pattern_costs.try_emplace(pattern, score);
            if (!added) it->second = std::min(it->second, score);
            return;
        }
        const auto i = assigned.size();
        const auto& course = courses[i];
        int students = 0;
        for (const auto& group : course.at("groupIds")) {
            students += find(normalized.at("groups"), group.get<std::string>()).at("size").get<int>();
        }
        for (std::size_t slot = 0; slot < slots.size(); ++slot) {
            for (std::size_t room = 0; room < rooms.size(); ++room) {
                if (rooms[room].at("capacity").get<int>() < students) continue;
                if (course.at("roomType") != "" && course.at("roomType") != rooms[room].at("type")) continue;
                const auto& available = rooms[room].at("availableSlots");
                if (!available.is_null() &&
                    std::find(available.begin(), available.end(), slots[slot].at("id")) == available.end()) continue;
                bool conflict = false;
                for (std::size_t other = 0; other < assigned.size(); ++other) {
                    if (assigned[other].first != slot) continue;
                    conflict = assigned[other].second == room ||
                               courses[other].at("teacherId") == course.at("teacherId");
                    for (const auto& group : course.at("groupIds")) {
                        const auto& other_groups = courses[other].at("groupIds");
                        conflict = conflict ||
                            std::find(other_groups.begin(), other_groups.end(), group) != other_groups.end();
                    }
                    if (conflict) break;
                }
                if (conflict) continue;
                assigned.emplace_back(slot, room);
                enumerate();
                assigned.pop_back();
            }
        }
    };
    enumerate();
    std::vector<std::int64_t> expected;
    for (const auto& [pattern, score] : pattern_costs) expected.push_back(score);
    std::sort(expected.begin(), expected.end());
    check(expected.size() >= 5, "exhaustive fixture needs at least five different time patterns");
    const auto result = timetable::solve(normalized, 5, 5.0);
    verify(data, result);
    check(result.at("variants").size() == 5, "expected five ranked building-aware variants");
    for (std::size_t rank = 0; rank < 5; ++rank) {
        const auto& variant = result.at("variants")[rank];
        check(variant.at("score") == expected[rank] && variant.at("optimal") == true,
              "building-aware room assignments or ranked bound differ from exhaustive optimum");
    }
}
void timeout_and_demo() {
    const auto data = timetable::demo_catalog();
    const auto timeout = timetable::solve(data, 2, 0.0);
    check(timeout.at("status") == "timeout" && timeout.at("variants").empty(),
          "an exhausted budget should report timeout");

    const auto result = timetable::solve(data, 3, 8.0);
    check((result.at("status") == "optimal" || result.at("status") == "feasible") &&
          !result.at("variants").empty(), "demo returned no feasible schedule");
    verify(data, result);
}

} // namespace

int main() {
    try {
        availability_capacity_and_type();
        known_objective();
        ranked_alternatives_and_daily_spread();
        room_conflict_and_room_symmetry();
        building_changes_across_gaps();
        unspecified_lesson_resets_building();
        building_assignment_and_time_optimization();
        building_backward_compatibility();
        building_ranks_match_exhaustive_search();
        timeout_and_demo();
        std::cout << "Solver checks passed.\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}

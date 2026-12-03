#include "timetable.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <iterator>
#include <limits>
#include <map>
#include <mutex>
#include <numeric>
#include <stdexcept>
#include <thread>
#include <tuple>
#include <unordered_map>
#include <utility>
#include <vector>

#include "ortools/sat/cp_model.h"

namespace timetable {
namespace {

namespace sat = operations_research::sat;
using operations_research::Domain;
using sat::BoolVar;
using sat::CpModelBuilder;
using sat::CpSolverStatus;
using sat::LinearExpr;
using Clock = std::chrono::steady_clock;

constexpr std::array day_names{
    "понедельник", "вторник", "среда", "четверг", "пятница", "суббота", "воскресенье"};

using SlotIndex = std::unordered_map<std::string, std::size_t>;
using Days = std::array<std::vector<std::size_t>, 7>;
using SlotVariables = std::vector<std::vector<BoolVar>>;
using Resources = std::vector<SlotVariables>;

struct Course {
    std::string id;
    std::string name;
    std::size_t teacher;
    std::vector<std::size_t> groups;
    std::string room_type;
    int sessions;
    int day_limit;
    std::int64_t students = 0;
};

struct RoomClass {
    std::string type;
    int building;
    std::int64_t max_required_seats;
    std::vector<std::vector<std::string>> rooms_by_slot;
};

struct RoomChoice {
    std::size_t room_class;
    BoolVar selected;
};

struct Placement {
    std::size_t course;
    std::size_t slot;
    BoolVar active;
    std::vector<RoomChoice> rooms;
};

struct Diagnostic {
    std::string label;
    std::vector<int> constraints;
};

struct Candidate {
    std::int64_t score;
    std::vector<std::size_t> pattern;
    Json entries;
};

SlotIndex index_by_id(const Json& items) {
    SlotIndex index;
    for (std::size_t i = 0; i < items.size(); ++i) {
        index.emplace(items[i].at("id").get<std::string>(), i);
    }
    return index;
}

std::vector<bool> open_slots(const Json& item, const SlotIndex& slots) {
    const auto& availability = item.at("availableSlots");
    std::vector<bool> open(slots.size(), availability.is_null());
    if (!availability.is_null()) {
        for (const auto& id : availability) {
            open.at(slots.at(id.get<std::string>())) = true;
        }
    }
    return open;
}

std::vector<Course> courses_from(const Json& catalog) {
    const auto& groups = catalog.at("groups");
    const auto group_index = index_by_id(groups);
    const auto teacher_index = index_by_id(catalog.at("teachers"));
    std::vector<Course> courses;
    for (const auto& item : catalog.at("courses")) {
        Course course{
            item.at("id").get<std::string>(), item.at("name").get<std::string>(),
            teacher_index.at(item.at("teacherId").get<std::string>()), {},
            item.at("roomType").get<std::string>(), item.at("sessions").get<int>(),
            item.at("maxPerDay").get<int>()};
        for (const auto& id : item.at("groupIds")) {
            const auto group = group_index.at(id.get<std::string>());
            course.groups.push_back(group);
            course.students += groups[group].at("size").get<int>();
        }
        courses.push_back(std::move(course));
    }
    return courses;
}

std::vector<RoomClass> room_classes_from(const Json& rooms, const std::vector<Course>& courses,
                                        const SlotIndex& slots, bool track_buildings) {
    std::unordered_map<std::string, std::vector<std::int64_t>> required_seats;
    for (const auto& course : courses) {
        required_seats[course.room_type].push_back(course.students);
    }
    for (auto& [type, sizes] : required_seats) {
        std::sort(sizes.begin(), sizes.end());
    }
    const auto largest_fitting = [&](const std::string& type, int capacity) -> std::int64_t {
        const auto it = required_seats.find(type);
        if (it == required_seats.end()) return -1;
        const auto next = std::upper_bound(it->second.begin(), it->second.end(), capacity);
        return next == it->second.begin() ? -1 : *std::prev(next);
    };

    // Rooms interchangeable for all courses share one capacity constraint per slot.
    std::map<std::tuple<std::string, std::int64_t, std::string>, std::size_t> class_index;
    std::map<std::string, int> buildings;
    std::vector<RoomClass> classes;
    for (const auto& room : rooms) {
        auto type = room.at("type").get<std::string>();
        if (!required_seats.contains(type)) type.clear();
        const auto capacity = room.at("capacity").get<int>();
        const auto threshold = std::max(largest_fitting("", capacity), largest_fitting(type, capacity));
        if (threshold < 0) continue;
        const auto building = track_buildings ? room.value("building", std::string{}) : std::string{};
        int building_code = 0;
        if (!building.empty()) {
            building_code = buildings.try_emplace(building, static_cast<int>(buildings.size()) + 1).first->second;
        }
        const auto [it, added] = class_index.try_emplace(
            std::tuple{type, threshold, building}, classes.size());
        if (added) {
            classes.push_back({type, building_code, threshold, std::vector<std::vector<std::string>>(slots.size())});
        }
        auto& room_class = classes[it->second];
        const auto open = open_slots(room, slots);
        const auto id = room.at("id").get<std::string>();
        for (std::size_t s = 0; s < open.size(); ++s) {
            if (open[s]) room_class.rooms_by_slot[s].push_back(id);
        }
    }
    for (auto& room_class : classes) {
        for (auto& rooms_at_slot : room_class.rooms_by_slot) {
            std::sort(rooms_at_slot.begin(), rooms_at_slot.end());
        }
    }
    return classes;
}

std::int64_t daily_capacity(std::size_t available, int limit) {
    const auto total = static_cast<std::int64_t>(available);
    return limit > 0 ? std::min(total, static_cast<std::int64_t>(limit)) : total;
}

void add_resource_constraints(CpModelBuilder& model, const Resources& resources, const Json& items,
                              const Days& days, int limit, const char* resource_label,
                              const std::vector<std::int64_t>& demand, Json& diagnostics,
                              std::vector<Diagnostic>& tracked) {
    for (std::size_t r = 0; r < resources.size(); ++r) {
        if (demand[r] == 0) continue;
        const auto label = std::string(resource_label) + " «" + items[r].at("name").get<std::string>() + "»";
        Diagnostic reason{label + " (пересечения и дневной лимит)", {}};
        std::int64_t weekly_capacity = 0;
        for (const auto& day : days) {
            std::size_t usable_slots = 0;
            LinearExpr daily_load;
            for (const auto slot : day) {
                const auto& variables = resources[r][slot];
                if (variables.empty()) continue;
                ++usable_slots;
                const auto load = LinearExpr::Sum(variables);
                daily_load += load;
                if (variables.size() > 1) {
                    reason.constraints.push_back(model.Build().constraints_size());
                    model.AddLessOrEqual(load, 1);
                }
            }
            weekly_capacity += daily_capacity(usable_slots, limit);
            if (limit > 0 && usable_slots > static_cast<std::size_t>(limit)) {
                reason.constraints.push_back(model.Build().constraints_size());
                model.AddLessOrEqual(daily_load, limit);
            }
        }
        if (weekly_capacity < demand[r]) {
            diagnostics.push_back(label + " — требуется пар в неделю: " + std::to_string(demand[r]) +
                                  ", возможно по доступным слотам и дневному лимиту: " +
                                  std::to_string(weekly_capacity) + ".");
        }
        if (!reason.constraints.empty()) tracked.push_back(std::move(reason));
    }
}

void add_room_constraints(CpModelBuilder& model, const Resources& room_use,
                          const std::vector<RoomClass>& classes, const Json& slots,
                          std::vector<Diagnostic>& tracked) {
    for (std::size_t s = 0; s < slots.size(); ++s) {
        Diagnostic reason{"Аудитории, " + std::string(day_names[slots[s].at("day").get<int>() - 1]) +
                              " " + slots[s].at("start").get<std::string>(), {}};
        for (std::size_t room_class = 0; room_class < classes.size(); ++room_class) {
            const auto& candidates = room_use[room_class][s];
            const auto capacity = classes[room_class].rooms_by_slot[s].size();
            if (candidates.size() > capacity) {
                reason.constraints.push_back(model.Build().constraints_size());
                model.AddLessOrEqual(LinearExpr::Sum(candidates), static_cast<std::int64_t>(capacity));
            }
        }
        if (!reason.constraints.empty()) tracked.push_back(std::move(reason));
    }
}

std::vector<BoolVar> occupied_slots(CpModelBuilder& model, const SlotVariables& resource,
                                    const std::vector<std::size_t>& day) {
    std::vector<BoolVar> occupied;
    for (const auto slot : day) {
        const auto& variables = resource[slot];
        if (variables.empty()) {
            occupied.push_back(model.FalseVar());
        } else if (variables.size() == 1) {
            occupied.push_back(variables.front());
        } else {
            auto busy = model.NewBoolVar();
            model.AddEquality(busy, LinearExpr::Sum(variables));
            occupied.push_back(busy);
        }
    }
    return occupied;
}

BoolVar either(CpModelBuilder& model, BoolVar first, BoolVar second) {
    const auto result = model.NewBoolVar();
    model.AddBoolOr({result.Not(), first, second});
    model.AddImplication(first, result);
    model.AddImplication(second, result);
    return result;
}

void add_gap_cost(CpModelBuilder& model, const std::vector<BoolVar>& occupied,
                  int weight, LinearExpr& objective) {
    if (occupied.size() < 3 || weight == 0) return;
    std::vector<BoolVar> after(occupied.size());
    after.back() = occupied.back();
    for (std::size_t i = occupied.size() - 2; i > 1; --i) {
        after[i] = either(model, occupied[i], after[i + 1]);
    }

    auto before = occupied.front();
    for (std::size_t i = 1; i + 1 < occupied.size(); ++i) {
        const auto gap = model.NewBoolVar();
        model.AddBoolAnd({before, after[i + 1], occupied[i].Not()}).OnlyEnforceIf(gap);
        model.AddBoolOr({before.Not(), after[i + 1].Not(), occupied[i], gap});
        objective += LinearExpr::Term(gap, weight);
        if (i + 2 < occupied.size()) before = either(model, before, occupied[i]);
    }
}

void add_building_cost(CpModelBuilder& model, const Resources& resources,
                       const std::vector<std::vector<LinearExpr>>& buildings,
                       const Days& days, const std::vector<std::int64_t>& demand,
                       int building_count, int weight, LinearExpr& objective) {
    if (weight == 0 || building_count < 2) return;
    for (std::size_t r = 0; r < resources.size(); ++r) {
        if (demand[r] < 2) continue;
        for (const auto& day : days) {
            auto previous = model.NewConstant(0);
            bool first = true;
            for (const auto slot : day) {
                const auto& choices = resources[r][slot];
                if (choices.empty()) continue;
                const auto current = model.NewIntVar(Domain(0, building_count));
                model.AddEquality(current, buildings[r][slot]);
                if (first) {
                    previous = current;
                    first = false;
                    continue;
                }

                const auto known_previous = model.NewBoolVar();
                const auto known_current = model.NewBoolVar();
                const auto different = model.NewBoolVar();
                const auto changed = model.NewBoolVar();
                model.AddGreaterThan(previous, 0).OnlyEnforceIf(known_previous);
                model.AddEquality(previous, 0).OnlyEnforceIf(known_previous.Not());
                model.AddGreaterThan(current, 0).OnlyEnforceIf(known_current);
                model.AddEquality(current, 0).OnlyEnforceIf(known_current.Not());
                model.AddNotEqual(previous, current).OnlyEnforceIf(different);
                model.AddEquality(previous, current).OnlyEnforceIf(different.Not());
                model.AddBoolAnd({known_previous, known_current, different}).OnlyEnforceIf(changed);
                model.AddBoolOr({known_previous.Not(), known_current.Not(), different.Not(), changed});
                objective += LinearExpr::Term(changed, weight);

                const auto busy = choices.size() == 1 ? choices.front() : model.NewBoolVar();
                if (choices.size() > 1) model.AddEquality(busy, LinearExpr::Sum(choices));
                const auto last = model.NewIntVar(Domain(0, building_count));
                // Empty slots preserve the preceding lesson. An unspecified lesson resets it to zero.
                model.AddEquality(last, current).OnlyEnforceIf(busy);
                model.AddEquality(last, previous).OnlyEnforceIf(busy.Not());
                previous = last;
            }
        }
    }
}
std::int64_t minimum_balance_cost(std::array<std::int64_t, 7> capacity, std::int64_t sessions) {
    // Each additional session on a day increases the triangular cost by that day's load.
    std::int64_t cost = 0;
    for (std::int64_t load = 0; sessions > 0; ++load) {
        const auto days = std::count_if(capacity.begin(), capacity.end(),
                                       [&](auto limit) { return limit > load; });
        if (days == 0) throw std::logic_error("Недостаточно доступных слотов для оценки нагрузки.");
        const auto added = std::min(sessions, static_cast<std::int64_t>(days));
        cost += added * load;
        sessions -= added;
    }
    return cost;
}

void add_resource_cost(CpModelBuilder& model, const Resources& resources, const Days& days,
                       const std::vector<std::int64_t>& demand, int limit, int gap_weight,
                       int balance_weight, LinearExpr& objective) {
    if (gap_weight == 0 && balance_weight == 0) return;
    for (std::size_t r = 0; r < resources.size(); ++r) {
        if (demand[r] < 2) continue;
        std::array<std::int64_t, 7> daily_capacities{};
        LinearExpr balance;
        for (std::size_t day_index = 0; day_index < days.size(); ++day_index) {
            const auto& day = days[day_index];
            const auto usable = std::count_if(day.begin(), day.end(),
                [&](std::size_t slot) { return !resources[r][slot].empty(); });
            const auto max_load = std::min(daily_capacity(usable, limit), demand[r]);
            daily_capacities[day_index] = max_load;
            if (max_load < 2) continue;
            const auto occupied = occupied_slots(model, resources[r], day);
            add_gap_cost(model, occupied, gap_weight, objective);
            if (balance_weight > 0) {
                const auto load = model.NewIntVar(Domain(0, max_load));
                const auto cost = model.NewIntVar(Domain(0, max_load * (max_load - 1) / 2));
                std::vector<std::int64_t> costs;
                for (std::int64_t n = 0; n <= max_load; ++n) {
                    costs.push_back(n * (n - 1) / 2);
                    if (n > 0 && n < max_load) {
                        model.AddGreaterOrEqual(cost, n * load - n * (n + 1) / 2);
                    }
                }
                model.AddEquality(load, LinearExpr::Sum(occupied));
                model.AddElement(load, costs, cost);
                balance += cost;
                objective += LinearExpr::Term(cost, balance_weight);
            }
        }
        if (balance_weight > 0) {
            const auto minimum = minimum_balance_cost(daily_capacities, demand[r]);
            if (minimum > 0) model.AddGreaterOrEqual(balance, minimum);
        }
    }
}

std::int64_t minimum_late_cost(const Resources& teachers, const Days& days,
                               const std::vector<std::int64_t>& demand, int limit) {
    std::int64_t cost = 0;
    for (std::size_t t = 0; t < teachers.size(); ++t) {
        if (demand[t] == 0) continue;
        std::vector<std::size_t> positions;
        for (const auto& day : days) {
            int daily = 0;
            for (std::size_t position = 0; position < day.size(); ++position) {
                if (teachers[t][day[position]].empty()) continue;
                positions.push_back(position);
                if (++daily == limit) break;
            }
        }
        std::sort(positions.begin(), positions.end());
        for (std::int64_t i = 0; i < demand[t]; ++i) cost += positions.at(i);
    }
    return cost;
}

std::vector<std::size_t> active_pattern(const std::vector<Placement>& placements,
                                        const sat::CpSolverResponse& response) {
    std::vector<std::size_t> pattern;
    for (std::size_t i = 0; i < placements.size(); ++i) {
        if (sat::SolutionBooleanValue(response, placements[i].active)) pattern.push_back(i);
    }
    return pattern;
}

Json schedule_entries(const std::vector<std::size_t>& pattern, const std::vector<Placement>& placements,
                      const std::vector<Course>& courses, const std::vector<RoomClass>& classes,
                      const Json& slots, const sat::CpSolverResponse& response) {
    std::vector<std::vector<Json>> entries_by_slot(slots.size());
    std::vector<std::vector<std::size_t>> used_rooms(classes.size(),
        std::vector<std::size_t>(slots.size()));
    for (const auto i : pattern) {
        const auto& placement = placements[i];
        const auto room = std::find_if(placement.rooms.begin(), placement.rooms.end(),
            [&](const auto& choice) { return sat::SolutionBooleanValue(response, choice.selected); });
        if (room == placement.rooms.end()) throw std::logic_error("У занятия отсутствует аудитория.");
        const auto r = room->room_class;
        const auto s = placement.slot;
        const auto& room_id = classes[r].rooms_by_slot[s].at(used_rooms[r][s]++);
        entries_by_slot[s].push_back({{"courseId", courses[placement.course].id},
                                       {"slotId", slots[s].at("id")}, {"roomId", room_id}});
    }
    Json entries = Json::array();
    for (auto& slot : entries_by_slot) {
        for (auto& entry : slot) entries.push_back(std::move(entry));
    }
    return entries;
}

void explain_conflict(const sat::CpModelProto& original, int hard_constraints, int hard_variables,
                      const std::vector<Diagnostic>& tracked, double seconds, Json& diagnostics) {
    if (seconds < 0.05 || tracked.empty()) return;
    auto model = original;
    model.clear_objective();
    model.mutable_constraints()->DeleteSubrange(hard_constraints, model.constraints_size() - hard_constraints);
    model.mutable_variables()->DeleteSubrange(hard_variables, model.variables_size() - hard_variables);
    const auto assumption_start = model.variables_size();
    for (const auto& item : tracked) {
        const auto literal = model.variables_size();
        auto* variable = model.add_variables();
        variable->add_domain(0);
        variable->add_domain(1);
        model.add_assumptions(literal);
        for (const auto constraint : item.constraints) {
            model.mutable_constraints(constraint)->add_enforcement_literal(literal);
        }
    }
    sat::SatParameters parameters;
    parameters.set_max_time_in_seconds(seconds);
    parameters.set_num_workers(1);
    const auto response = sat::SolveWithParameters(model, parameters);
    if (response.status() != CpSolverStatus::INFEASIBLE) return;
    const auto& core = response.sufficient_assumptions_for_infeasibility();
    if (core.empty()) return;
    diagnostics.push_back("Обнаружен конфликт между перечисленными условиями. Проверьте доступность, "
                          "число пар и дневные лимиты для этих позиций.");
    constexpr int display_limit = 16;
    for (int i = 0; i < std::min(display_limit, core.size()); ++i) {
        diagnostics.push_back(tracked.at(core.Get(i) - assumption_start).label);
    }
    if (core.size() > display_limit) {
        diagnostics.push_back("Других условий в конфликте: " + std::to_string(core.size() - display_limit) + ".");
    }
}

} // namespace

Json solve(const Json& catalog, int alternatives, double seconds) {
    const auto started = Clock::now();
    const auto remaining = [&] {
        return seconds - std::chrono::duration<double>(Clock::now() - started).count();
    };
    Json result{{"status", "timeout"}, {"message", "Время поиска истекло. Допустимое расписание пока не найдено."},
                {"variants", Json::array()}, {"diagnostics", Json::array()}};
    const auto finish = [&] {
        result["elapsedSeconds"] = std::chrono::duration<double>(Clock::now() - started).count();
        return result;
    };
    const auto infeasible = [&] {
        result["status"] = "infeasible";
        result["message"] = "Составить расписание с этими ограничениями невозможно.";
        return finish();
    };
    if (remaining() <= 0) return finish();
    if (alternatives < 1) throw std::invalid_argument("Нужен хотя бы один вариант расписания.");

    const auto& slots = catalog.at("slots");
    const auto& groups = catalog.at("groups");
    const auto& teachers = catalog.at("teachers");
    const auto& rules = catalog.at("rules");
    const auto group_limit = rules.at("groupMaxPerDay").get<int>();
    const auto teacher_limit = rules.at("teacherMaxPerDay").get<int>();
    const auto courses = courses_from(catalog);
    if (courses.empty()) {
        result["status"] = "optimal";
        result["message"] = "В учебном плане пока нет занятий.";
        result["variants"].push_back({{"score", 0}, {"bound", 0}, {"optimal", true}, {"entries", Json::array()}});
        return finish();
    }

    const auto slot_index = index_by_id(slots);
    Days days;
    std::vector<std::size_t> slot_day;
    std::vector<std::size_t> slot_position;
    for (std::size_t s = 0; s < slots.size(); ++s) {
        const auto day = static_cast<std::size_t>(slots[s].at("day").get<int>() - 1);
        slot_day.push_back(day);
        slot_position.push_back(days.at(day).size());
        days[day].push_back(s);
    }
    const auto building_weight = rules.value("buildingChangeWeight", 0);
    const auto classes = room_classes_from(catalog.at("rooms"), courses, slot_index, building_weight > 0);
    int building_count = 0;
    for (const auto& room_class : classes) building_count = std::max(building_count, room_class.building);
    auto& diagnostics = result["diagnostics"];
    std::int64_t room_capacity = 0;
    for (const auto& room_class : classes) {
        for (const auto& available : room_class.rooms_by_slot) room_capacity += available.size();
    }
    const auto total_demand = std::accumulate(courses.begin(), courses.end(), std::int64_t{0},
        [](auto total, const auto& course) { return total + course.sessions; });
    if (room_capacity > 0 && room_capacity < total_demand) {
        diagnostics.push_back("Для всех дисциплин требуется пар в неделю: " +
            std::to_string(total_demand) + ", подходящих свободных аудиторий по всем слотам: " +
            std::to_string(room_capacity) + ".");
        return infeasible();
    }
    std::vector<std::vector<bool>> teacher_open;
    for (const auto& teacher : teachers) teacher_open.push_back(open_slots(teacher, slot_index));

    CpModelBuilder model;
    Resources group_use(groups.size(), SlotVariables(slots.size()));
    Resources teacher_use(teachers.size(), SlotVariables(slots.size()));
    Resources room_use(classes.size(), SlotVariables(slots.size()));
    const bool track_buildings = building_weight > 0 && building_count > 1;
    std::vector<std::vector<LinearExpr>> group_buildings(
        track_buildings ? groups.size() : 0, std::vector<LinearExpr>(slots.size()));
    std::vector<std::vector<LinearExpr>> teacher_buildings(
        track_buildings ? teachers.size() : 0, std::vector<LinearExpr>(slots.size()));
    std::vector<std::int64_t> group_demand(groups.size());
    std::vector<std::int64_t> teacher_demand(teachers.size());
    std::vector<Placement> placements;
    std::vector<Diagnostic> tracked;

    for (std::size_t c = 0; c < courses.size(); ++c) {
        const auto& course = courses[c];
        std::vector<std::size_t> compatible;
        for (std::size_t r = 0; r < classes.size(); ++r) {
            if (course.students <= classes[r].max_required_seats &&
                (course.room_type.empty() || course.room_type == classes[r].type)) {
                compatible.push_back(r);
            }
        }
        teacher_demand[course.teacher] += course.sessions;
        for (const auto g : course.groups) group_demand[g] += course.sessions;

        std::array<std::vector<BoolVar>, 7> daily;
        std::vector<BoolVar> weekly;
        std::vector<std::size_t> available_rooms;
        for (std::size_t s = 0; s < slots.size(); ++s) {
            if (!teacher_open[course.teacher][s]) continue;
            available_rooms.clear();
            for (const auto r : compatible) {
                if (!classes[r].rooms_by_slot[s].empty()) available_rooms.push_back(r);
            }
            if (available_rooms.empty()) continue;

            Placement placement{c, s, model.NewBoolVar(), {}};
            LinearExpr room_selected;
            for (const auto r : available_rooms) {
                const auto selected = available_rooms.size() == 1 ? placement.active : model.NewBoolVar();
                placement.rooms.push_back({r, selected});
                room_use[r][s].push_back(selected);
                room_selected += selected;
                if (track_buildings && classes[r].building > 0) {
                    const auto building = LinearExpr::Term(selected, classes[r].building);
                    for (const auto g : course.groups) group_buildings[g][s] += building;
                    teacher_buildings[course.teacher][s] += building;
                }
            }
            if (available_rooms.size() > 1) model.AddEquality(room_selected, placement.active);

            for (const auto g : course.groups) group_use[g][s].push_back(placement.active);
            teacher_use[course.teacher][s].push_back(placement.active);
            weekly.push_back(placement.active);
            daily[slot_day[s]].push_back(placement.active);
            placements.push_back(std::move(placement));
        }

        Diagnostic reason{"Дисциплина «" + course.name + "» (число пар и дневной лимит)", {}};
        reason.constraints.push_back(model.Build().constraints_size());
        model.AddEquality(LinearExpr::Sum(weekly), course.sessions);
        std::int64_t capacity = 0;
        for (const auto& day : daily) {
            if (course.day_limit > 0 && day.size() > static_cast<std::size_t>(course.day_limit)) {
                reason.constraints.push_back(model.Build().constraints_size());
                model.AddLessOrEqual(LinearExpr::Sum(day), course.day_limit);
            }
            auto day_capacity = daily_capacity(day.size(), course.day_limit);
            day_capacity = daily_capacity(day_capacity, group_limit);
            day_capacity = daily_capacity(day_capacity, teacher_limit);
            capacity += day_capacity;
        }
        if (capacity < course.sessions) {
            std::string detail;
            if (compatible.empty()) {
                detail = "Подходящая аудитория отсутствует. Требуемых мест: " +
                         std::to_string(course.students) + ".";
                if (!course.room_type.empty()) detail += " Тип аудитории: " + course.room_type + ".";
            } else if (weekly.size() < static_cast<std::size_t>(course.sessions)) {
                detail = "Проверьте, в какие слоты одновременно доступны преподаватель и подходящая аудитория.";
            } else {
                detail = "Проверьте дневные лимиты или добавьте доступные дни.";
            }
            diagnostics.push_back("«" + course.name + "» — требуется пар в неделю: " +
                                  std::to_string(course.sessions) + ", доступно: " +
                                  std::to_string(capacity) + ". " + detail);
        }
        tracked.push_back(std::move(reason));
        if (remaining() <= 0) return diagnostics.empty() ? finish() : infeasible();
    }

    add_resource_constraints(model, group_use, groups, days, group_limit, "Группа",
                             group_demand, diagnostics, tracked);
    add_resource_constraints(model, teacher_use, teachers, days, teacher_limit, "Преподаватель",
                             teacher_demand, diagnostics, tracked);
    if (!diagnostics.empty()) return infeasible();
    add_room_constraints(model, room_use, classes, slots, tracked);
    const auto hard_constraints = model.Build().constraints_size();
    const auto hard_variables = model.Build().variables_size();

    LinearExpr objective;
    const auto late_weight = rules.at("lateWeight").get<int>();
    if (late_weight > 0) {
        LinearExpr lateness;
        for (const auto& placement : placements) {
            const auto position = static_cast<std::int64_t>(slot_position[placement.slot]);
            if (position > 0) lateness += LinearExpr::Term(placement.active, position);
        }
        const auto minimum = minimum_late_cost(teacher_use, days, teacher_demand, teacher_limit);
        if (minimum > 0) model.AddGreaterOrEqual(lateness, minimum);
        objective += late_weight * lateness;
    }
    const auto balance_weight = rules.at("balanceWeight").get<int>();
    add_resource_cost(model, group_use, days, group_demand, group_limit,
                      rules.at("groupGapWeight").get<int>(), balance_weight, objective);
    add_resource_cost(model, teacher_use, days, teacher_demand, teacher_limit,
                      rules.at("teacherGapWeight").get<int>(), balance_weight, objective);
    add_building_cost(model, group_use, group_buildings, days, group_demand,
                      building_count, building_weight, objective);
    add_building_cost(model, teacher_use, teacher_buildings, days, teacher_demand,
                      building_count, building_weight, objective);
    model.Minimize(objective);

    std::vector<Candidate> candidates;
    std::size_t excluded_count = 0;
    std::mutex candidates_mutex;
    const auto requested = static_cast<std::size_t>(alternatives);
    const auto remember = [&](const sat::CpSolverResponse& response) {
        const auto score = sat::SolutionIntegerValue(response, objective);
        const std::scoped_lock lock(candidates_mutex);
        if (candidates.size() == requested && score >= candidates.back().score) return;
        auto pattern = active_pattern(placements, response);
        const auto previous = std::find_if(candidates.begin(), candidates.end(),
            [&](const auto& item) { return item.pattern == pattern; });
        if (previous != candidates.end()) {
            if (previous->score <= score) return;
            candidates.erase(previous);
        }
        const auto position = std::upper_bound(candidates.begin(), candidates.end(), score,
            [](auto value, const auto& item) { return value < item.score; });
        auto entries = schedule_entries(pattern, placements, courses, classes, slots, response);
        candidates.insert(position, Candidate{score, std::move(pattern), std::move(entries)});
        if (candidates.size() > requested) candidates.pop_back();
    };

    std::int64_t unseen_bound = 0;
    std::vector<std::int64_t> excluded_bounds;
    const auto workers = std::clamp(std::thread::hardware_concurrency(), 1u, 8u);
    bool try_full_budget = false;
    while (excluded_count < requested && remaining() > 0) {
        sat::SatParameters parameters;
        const auto left = remaining();
        const auto pending = requested - excluded_count;
        const auto share = try_full_budget || pending == 1 ? 1.0 : (excluded_count == 0 ? 0.7 : 1.0 / pending);
        parameters.set_max_time_in_seconds(std::max(0.001, left * share));
        parameters.set_num_workers(workers);

        sat::Model search;
        search.Add(sat::NewSatParameters(parameters));
        // Keep improving incumbents so a deadline still allows several distinct suggestions.
        if (requested > 1) search.Add(sat::NewFeasibleSolutionObserver(remember));
        const auto response = sat::SolveCpModel(model.Build(), &search);
        switch (response.status()) {
            case CpSolverStatus::INFEASIBLE:
                if (excluded_count == 0) {
                    explain_conflict(model.Build(), hard_constraints, hard_variables, tracked,
                                     std::min(1.5, remaining()), diagnostics);
                    if (diagnostics.empty()) {
                        diagnostics.push_back("Проверьте узкие места — общие преподаватели и группы, "
                                              "редкие типы аудиторий, совпадающие интервалы доступности "
                                              "и слишком низкие дневные лимиты.");
                    }
                    return infeasible();
                }
                unseen_bound = std::numeric_limits<std::int64_t>::max();
                break;
            case CpSolverStatus::MODEL_INVALID:
                throw std::runtime_error("CP-SAT: " + response.solution_info());
            case CpSolverStatus::UNKNOWN:
                if (share < 1.0 && remaining() > 0) {
                    try_full_budget = true;
                    continue;
                }
                break;
            case CpSolverStatus::FEASIBLE:
            case CpSolverStatus::OPTIMAL: {
                const auto score = sat::SolutionIntegerValue(response, objective);
                const auto bound = static_cast<std::int64_t>(std::ceil(response.best_objective_bound() - 1e-6));
                if (bound <= score && std::llround(response.objective_value()) == score) {
                    unseen_bound = std::max(unseen_bound, bound);
                }
                remember(response);
                excluded_bounds.push_back(building_weight > 0 ? unseen_bound : score);
                ++excluded_count;
                if (excluded_count < requested) {
                    std::vector<BoolVar> changed;
                    for (const auto i : active_pattern(placements, response)) {
                        changed.push_back(placements[i].active.Not());
                    }
                    model.AddBoolOr(changed);
                }
                try_full_budget = false;
                continue;
            }
            default:
                throw std::runtime_error("Неизвестный статус CP-SAT.");
        }
        break;
    }

    std::sort(excluded_bounds.begin(), excluded_bounds.end());
    for (std::size_t rank = 0; rank < candidates.size(); ++rank) {
        auto& candidate = candidates[rank];
        // Excluding a time pattern also excludes its still-unseen room assignments.
        const auto ranked_bound = rank < excluded_bounds.size()
            ? std::min(unseen_bound, excluded_bounds[rank]) : unseen_bound;
        const auto bound = std::min(candidate.score, ranked_bound);
        result["variants"].push_back({{"score", candidate.score}, {"bound", bound},
                                      {"optimal", candidate.score == bound},
                                      {"entries", std::move(candidate.entries)}});
    }
    if (!candidates.empty()) {
        const bool optimal = result["variants"].front().at("optimal").get<bool>();
        result["status"] = optimal ? "optimal" : "feasible";
        result["message"] = optimal ? "Оптимальность лучшего варианта доказана."
                                    : "Найдено допустимое расписание. Оптимальность пока не доказана.";
    }
    return finish();
}

} // namespace timetable

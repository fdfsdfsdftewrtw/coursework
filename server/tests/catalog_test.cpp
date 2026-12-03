#include "timetable.hpp"

#include <algorithm>
#include <array>
#include <iostream>
#include <limits>
#include <numeric>
#include <set>
#include <string>
#include <stdexcept>

namespace {
using timetable::Json;

void expect(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

template<class Action>
void expect_invalid(Action action, const char* message) {
    try {
        action();
    } catch (const std::invalid_argument&) {
        return;
    }
    throw std::runtime_error(message);
}

void template_expansion() {
    auto catalog = timetable::demo_catalog();
    catalog.erase("templates");
    catalog["groups"][0].erase("year");
    catalog["groups"][0].erase("templateId");
    catalog["groups"][0].erase("teacherAssignments");
    catalog["rooms"][0].erase("building");
    catalog["rules"].erase("buildingChangeWeight");
    catalog = timetable::validate_catalog(catalog);
    expect(catalog["templates"].empty() && catalog["groups"][0]["year"] == 0 &&
        catalog["rooms"][0]["building"] == "" && catalog["rules"]["buildingChangeWeight"] == 0,
        "Legacy data defaults should preserve prior scheduling");
    expect(timetable::expand_catalog(catalog) == catalog, "Manual loads should stay intact");

    catalog["templates"] = Json::array({{{"id","program"}, {"name","Program"}, {"subjects", Json::array({
        {{"id","intro"},{"name","Introduction"},{"year",1},{"sessions",2},{"maxPerDay",1},{"roomType","Lab"}},
        {{"id","advanced"},{"name","Advanced"},{"year",2},{"sessions",3},{"maxPerDay",0},{"roomType",""}}
    })}}});
    auto& group = catalog["groups"][0];
    group["year"] = 2;
    group["templateId"] = "program";
    expect_invalid([&] { timetable::expand_catalog(timetable::validate_catalog(catalog)); },
        "An unassigned subject must block generation");
    group["teacherAssignments"] = {{"intro", "volkov"}};
    expect_invalid([&] { timetable::validate_catalog(catalog); }, "Assignment from a different year must be rejected");
    group["teacherAssignments"] = {{"advanced", "missing"}};
    expect_invalid([&] { timetable::validate_catalog(catalog); }, "Unknown teacher must be rejected");
    group["teacherAssignments"]["advanced"] = "volkov";

    const auto expanded = timetable::expand_catalog(timetable::validate_catalog(catalog));
    expect(expanded["courses"].size() == catalog["courses"].size() + 1, "One course should be materialized");
    const auto& load = expanded["courses"].back();
    expect(load["teacherId"] == "volkov" && load["name"] == "Advanced" && load["sessions"] == 3 &&
        load["groupIds"] == Json::array({group["id"]}), "Expanded course must use designated group, teacher and year");
}

void test_profiles() {
    const auto small = timetable::test_catalog("small", 42, false);
    const auto medium = timetable::test_catalog("medium", 42, false);
    const auto large = timetable::test_catalog("large", 42, false);
    expect(small == timetable::test_catalog("small", 42, false), "Dataset generation should be reproducible");
    expect(small != timetable::test_catalog("small", 43, false), "A different seed should change the dataset");
    expect(small["catalog"]["groups"].size() == 4 && medium["catalog"]["groups"].size() == 12 &&
        large["catalog"]["groups"].size() == 30, "Dataset sizes should match the visible profile labels");
    const auto impossible = timetable::test_catalog("small", 42, true);
    const auto result = timetable::solve(timetable::expand_catalog(impossible.at("catalog")), 1, 1);
    expect(result["status"] == "infeasible" && !result["diagnostics"].empty(),
        "The impossible scenario must produce a proved conflict");
}
void varied_profiles_and_summary() {
    const std::array scenarios{"balanced", "technical", "humanities"};
    const std::array profiles{"small", "medium", "large"};
    const std::array expected_groups{4, 12, 30};
    const std::array<std::uint32_t, 4> seeds{0, 42, 43, std::numeric_limits<std::uint32_t>::max()};
    std::set<Json> subjects_by_scenario;
    for (const auto* scenario : scenarios) {
        for (std::size_t profile = 0; profile < profiles.size(); ++profile) {
            for (const auto seed : seeds) {
                const auto generated = timetable::test_catalog(profiles[profile], seed, false, scenario);
                const auto& catalog = generated.at("catalog");
                const auto& summary = generated.at("summary");
                const auto expanded = timetable::expand_catalog(catalog);
                expect(catalog.at("groups").size() == expected_groups[profile],
                       "Scenario must preserve the requested group count");
                expect(!catalog.at("templates").empty() && !catalog.at("courses").empty(),
                       "Every scenario must contain templates and manual loads");
                expect(std::all_of(catalog.at("groups").begin(), catalog.at("groups").end(), [](const auto& group) {
                    return !group.at("templateId").is_null() && group.at("teacherAssignments").size() == 6;
                }), "Generated groups must be linked to complete teacher-assigned yearly templates");
                expect(std::any_of(catalog.at("courses").begin(), catalog.at("courses").end(), [](const auto& course) {
                    return course.at("groupIds").size() > 1;
                }), "Generated manual loads must include shared lectures");
                const auto sessions = std::accumulate(expanded.at("courses").begin(), expanded.at("courses").end(), 0,
                    [](int total, const auto& course) { return total + course.at("sessions").template get<int>(); });
                expect(summary.at("courses") == expanded.at("courses").size() &&
                       summary.at("sessions") == sessions &&
                       summary.at("manualCourses") == catalog.at("courses").size() &&
                       summary.at("templateCourses") ==
                           expanded.at("courses").size() - catalog.at("courses").size(),
                       "Visible counts must include the effective template-generated courses and sessions");
                expect(summary.at("scenario") == scenario && summary.at("guaranteedFeasible") == true,
                       "Scenario identity and witness guarantee must be included");
                if (profile == 0 && seed == 42) subjects_by_scenario.insert(catalog.at("templates"));
            }
        }
        auto feasible = timetable::expand_catalog(timetable::test_catalog("small", 42, false, scenario).at("catalog"));
        for (const auto* weight : {"groupGapWeight", "teacherGapWeight", "balanceWeight",
                                   "lateWeight", "buildingChangeWeight"}) feasible["rules"][weight] = 0;
        const auto solution = timetable::solve(feasible, 1, 5);
        expect(solution.at("status") == "optimal" && !solution.at("variants").empty(),
               "An ordinary scenario must admit a complete feasible schedule");

        const auto impossible = timetable::test_catalog("small", 42, true, scenario);
        const auto result = timetable::solve(timetable::expand_catalog(impossible.at("catalog")), 1, 1);
        expect(result.at("status") == "infeasible" && !result.at("diagnostics").empty(),
               "Every impossible scenario must retain a proved hard conflict");
    }
    expect(subjects_by_scenario.size() == scenarios.size(), "Scenarios must have distinct curricula");
    const auto first = timetable::test_catalog("small", 42, false, "balanced");
    const auto second = timetable::test_catalog("small", 43, false, "balanced");
    expect(first.at("catalog").at("templates") != second.at("catalog").at("templates") &&
           first.at("catalog").at("rules") != second.at("catalog").at("rules"),
           "Seed variation must change loads and balancing parameters");
    expect_invalid([] { timetable::test_catalog("small", 42, false, "unknown"); },
                   "Unknown dataset scenarios must be rejected");
}
}

int main() {
    try {
        template_expansion();
        test_profiles();
        varied_profiles_and_summary();
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}

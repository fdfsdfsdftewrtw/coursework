#pragma once
#include <cstdint>
#include <string>
#include <nlohmann/json.hpp>

namespace timetable {
using Json = nlohmann::json;

Json validate_catalog(Json catalog);
Json expand_catalog(const Json& catalog);
Json demo_catalog();
Json test_catalog(const std::string& profile, std::uint32_t seed, bool impossible,
                  const std::string& scenario = "balanced");
Json solve(const Json& catalog, int alternatives, double seconds);
}

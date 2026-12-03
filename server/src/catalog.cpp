#include "timetable.hpp"

#include <algorithm>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>

namespace timetable {
namespace {
using Ids = std::unordered_set<std::string>;

[[noreturn]] void invalid(const std::string& path, const std::string& description) {
    throw std::invalid_argument(path + " — " + description);
}

const Json& field(const Json& object, const char* key, const std::string& path) {
    if (!object.is_object()) invalid(path, "ожидается объект");
    const auto value = object.find(key);
    if (value == object.end()) invalid(path, "заполните поле " + std::string(key));
    return *value;
}

const Json& array(const Json& value, std::size_t maximum, const std::string& path) {
    if (!value.is_array() || value.size() > maximum) {
        invalid(path, "ожидается список, максимум " + std::to_string(maximum) + " записей");
    }
    return value;
}

int number(const Json& value, int minimum, int maximum, const std::string& path) {
    if (value.is_number_unsigned()) {
        const auto n = value.get<std::uint64_t>();
        if (n >= static_cast<std::uint64_t>(minimum) && n <= static_cast<std::uint64_t>(maximum)) {
            return static_cast<int>(n);
        }
    } else if (value.is_number_integer()) {
        const auto n = value.get<std::int64_t>();
        if (n >= minimum && n <= maximum) return static_cast<int>(n);
    }
    invalid(path, "введите целое число от " + std::to_string(minimum) + " до " + std::to_string(maximum));
}

std::string string(const Json& value, const std::string& path, bool allow_empty = false) {
    if (!value.is_string()) invalid(path, "ожидается текст");
    auto result = value.get<std::string>();
    const auto start = result.find_first_not_of(" \t\r\n");
    if (start == std::string::npos) {
        if (allow_empty) return {};
        invalid(path, "введите значение");
    }
    result = result.substr(start, result.find_last_not_of(" \t\r\n") - start + 1);
    if (result.size() > 240 || std::any_of(result.begin(), result.end(), [](unsigned char c) {
        return c < 32 || c == 127;
    })) invalid(path, "введите текст до 240 байт без управляющих символов");
    return result;
}

std::string identifier(const Json& value, const std::string& path, bool login = false) {
    auto result = string(value, path);
    if (result.size() > 64 || !std::all_of(result.begin(), result.end(), [login](unsigned char c) {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
               (c >= '0' && c <= '9') || c == '-' || c == '_' || (login && (c == '.' || c == '@'));
    })) invalid(path, login ? "допустимы латинские буквы, цифры и символы . @ _ -" :
                            "допустимы латинские буквы, цифры и символы _ -");
    return result;
}

int minute(const std::string& time, const std::string& path) {
    const auto digit = [](char c) { return c >= '0' && c <= '9'; };
    if (time.size() != 5 || time[2] != ':' || !digit(time[0]) || !digit(time[1]) ||
        !digit(time[3]) || !digit(time[4])) invalid(path, "введите время в формате ЧЧ:ММ");
    const int hours = (time[0] - '0') * 10 + time[1] - '0';
    const int minutes = (time[3] - '0') * 10 + time[4] - '0';
    if (hours >= 24 || minutes >= 60) invalid(path, "введите время в формате ЧЧ:ММ");
    return hours * 60 + minutes;
}

std::string add_id(const Json& row, Ids& ids, const std::string& path) {
    const auto id = identifier(field(row, "id", path), path);
    if (!ids.insert(id).second) invalid(path, "идентификатор уже используется");
    return id;
}

Json references(const Json& value, const Ids& existing, const std::string& path,
                bool nullable, std::size_t maximum) {
    if (nullable && value.is_null()) return nullptr;
    Json result = Json::array();
    Ids seen;
    for (const auto& item : array(value, maximum, path)) {
        const auto id = identifier(item, path);
        if (!existing.contains(id)) invalid(path, "ссылка на удалённую или неизвестную запись " + id);
        if (!seen.insert(id).second) invalid(path, "повторяется запись " + id);
        result.push_back(id);
    }
    return result;
}
void validate_assignments(const Json& catalog) {
    std::unordered_map<std::string, const Json*> plans;
    Ids teacher_ids;
    for (const auto& plan : catalog.at("templates")) plans.emplace(plan.at("id").get<std::string>(), &plan);
    for (const auto& teacher : catalog.at("teachers")) teacher_ids.insert(teacher.at("id").get<std::string>());
    for (const auto& group : catalog.at("groups")) {
        const auto& assignments = group.at("teacherAssignments");
        const auto path = "Группа " + group.at("name").get<std::string>();
        if (group.at("templateId").is_null()) {
            if (!assignments.empty()) invalid(path, "назначения требуют учебного шаблона");
            continue;
        }
        const auto plan = plans.find(group.at("templateId").get<std::string>());
        if (plan == plans.end()) invalid(path, "выберите существующий шаблон");
        Ids subject_ids;
        for (const auto& subject : plan->second->at("subjects")) {
            if (subject.at("year") == group.at("year")) subject_ids.insert(subject.at("id").get<std::string>());
        }
        if (subject_ids.empty()) invalid(path, "в шаблоне нет дисциплин для указанного курса");
        for (const auto& [subject, teacher] : assignments.items()) {
            if (!subject_ids.contains(subject)) invalid(path, "назначение ссылается на дисциплину другого курса или удалённую дисциплину");
            if (!teacher.is_string() || !teacher_ids.contains(teacher.get<std::string>())) {
                invalid(path, "назначен удалённый или неизвестный преподаватель");
            }
        }
    }
}
}  // namespace

Json validate_catalog(Json catalog) {
    Json result = Json::object();
    Ids slots, groups, rooms, teachers, logins{"admin"}, courses, templates;
    Json slot_rows = Json::array();
    for (const auto& row : array(field(catalog, "slots", "Данные"), 84, "Пары недели")) {
        const auto path = "Пара недели №" + std::to_string(slot_rows.size() + 1);
        const auto id = add_id(row, slots, path);
        const int day = number(field(row, "day", path), 1, 7, path + ", день");
        const auto start = string(field(row, "start", path), path);
        const auto end = string(field(row, "end", path), path);
        if (minute(start, path) >= minute(end, path)) invalid(path, "окончание должно быть позже начала");
        slot_rows.push_back({{"id", id}, {"day", day}, {"start", start}, {"end", end}});
    }
    std::sort(slot_rows.begin(), slot_rows.end(), [](const Json& a, const Json& b) {
        if (a.at("day") != b.at("day")) return a.at("day") < b.at("day");
        return a.at("start") < b.at("start");
    });
    for (std::size_t i = 1; i < slot_rows.size(); ++i) {
        const auto& previous = slot_rows[i - 1];
        const auto& current = slot_rows[i];
        if (previous.at("day") == current.at("day") && current.at("start") < previous.at("end")) {
            invalid("Пары недели", "интервалы " + previous.at("start").get<std::string>() + " и " +
                    current.at("start").get<std::string>() + " пересекаются в один день");
        }
    }
    result["slots"] = std::move(slot_rows);

    for (const auto* key : {"groups", "rooms", "teachers", "courses", "templates"}) result[key] = Json::array();
    const auto input_templates = catalog.value("templates", Json::array());
    for (const auto& row : array(input_templates, 100, "Учебные шаблоны")) {
        const auto path = "Шаблон №" + std::to_string(result["templates"].size() + 1);
        const auto id = add_id(row, templates, path);
        const auto name = string(field(row, "name", path), path);
        Ids subject_ids;
        Json subjects = Json::array();
        for (const auto& subject : array(field(row, "subjects", path), 150, path + ", дисциплины")) {
            const auto subject_path = path + ", дисциплина №" + std::to_string(subjects.size() + 1);
            subjects.push_back({
                {"id", add_id(subject, subject_ids, subject_path)},
                {"name", string(field(subject, "name", subject_path), subject_path)},
                {"year", number(field(subject, "year", subject_path), 1, 8, subject_path + ", курс")},
                {"sessions", number(field(subject, "sessions", subject_path), 1, 84, subject_path + ", пар в неделю")},
                {"maxPerDay", number(field(subject, "maxPerDay", subject_path), 0, 24, subject_path + ", пар в день")},
                {"roomType", string(field(subject, "roomType", subject_path), subject_path, true)},
            });
        }
        result["templates"].push_back({{"id", id}, {"name", name}, {"subjects", std::move(subjects)}});
    }
    for (const auto& row : array(field(catalog, "groups", "Данные"), 500, "Группы")) {
        const auto path = "Группа №" + std::to_string(result["groups"].size() + 1);
        const auto id = add_id(row, groups, path);
        const auto name = string(field(row, "name", path), path);
        const auto size = number(field(row, "size", path), 1, 5000, path + ", численность");
        const auto year = number(row.value("year", Json(0)), 0, 8, path + ", курс");
        auto plan = row.value("templateId", Json(nullptr));
        if (plan == "") plan = nullptr;
        if (!plan.is_null()) plan = identifier(plan, path + ", шаблон");
        const auto assignments = row.value("teacherAssignments", Json::object());
        if (!assignments.is_object() || assignments.size() > 150) invalid(path, "ожидается список назначений преподавателей");
        result["groups"].push_back({{"id", id}, {"name", name}, {"size", size}, {"year", year},
            {"templateId", plan}, {"teacherAssignments", assignments}});
    }
    for (const auto& row : array(field(catalog, "rooms", "Данные"), 250, "Аудитории")) {
        const auto path = "Аудитория №" + std::to_string(result["rooms"].size() + 1);
        const auto id = add_id(row, rooms, path);
        const auto name = string(field(row, "name", path), path);
        const auto capacity = number(field(row, "capacity", path), 1, 10000, path + ", вместимость");
        const auto type = string(field(row, "type", path), path, true);
        const auto building = string(row.value("building", Json("")), path + ", корпус", true);
        const auto availability = references(field(row, "availableSlots", path), slots, path + ", доступность", true, 84);
        result["rooms"].push_back({{"id", id}, {"name", name}, {"capacity", capacity}, {"type", type},
                                   {"building", building}, {"availableSlots", availability}});
    }
    for (const auto& row : array(field(catalog, "teachers", "Данные"), 500, "Преподаватели")) {
        const auto path = "Преподаватель №" + std::to_string(result["teachers"].size() + 1);
        const auto id = add_id(row, teachers, path);
        const auto name = string(field(row, "name", path), path);
        const auto login = identifier(field(row, "login", path), path + ", логин", true);
        if (!logins.insert(login).second) invalid(path, "логин уже используется или зарезервирован");
        const auto availability = references(field(row, "availableSlots", path), slots, path + ", доступность", true, 84);
        result["teachers"].push_back({{"id", id}, {"name", name}, {"login", login}, {"availableSlots", availability}});
    }
    for (const auto& row : array(field(catalog, "courses", "Данные"), 1500, "Учебная нагрузка")) {
        const auto path = "Нагрузка №" + std::to_string(result["courses"].size() + 1);
        const auto id = add_id(row, courses, path);
        const auto name = string(field(row, "name", path), path);
        const auto teacher = identifier(field(row, "teacherId", path), path + ", преподаватель");
        if (!teachers.contains(teacher)) invalid(path, "выберите существующего преподавателя");
        const auto participants = references(field(row, "groupIds", path), groups, path + ", группы", false, 500);
        if (participants.empty()) invalid(path, "выберите хотя бы одну группу");
        const auto type = string(field(row, "roomType", path), path, true);
        const auto sessions = number(field(row, "sessions", path), 1, 84, path + ", пар в неделю");
        const auto maximum = number(field(row, "maxPerDay", path), 0, 24, path + ", пар в день");
        result["courses"].push_back({{"id", id}, {"name", name}, {"teacherId", teacher},
            {"groupIds", participants}, {"roomType", type}, {"sessions", sessions}, {"maxPerDay", maximum}});
    }

    const auto& rules = field(catalog, "rules", "Данные");
    for (const auto* key : {"groupMaxPerDay", "teacherMaxPerDay"}) {
        result["rules"][key] = number(field(rules, key, "Ограничения"), 0, 24, "Дневной лимит");
    }
    for (const auto* key : {"groupGapWeight", "teacherGapWeight", "balanceWeight", "lateWeight"}) {
        result["rules"][key] = number(field(rules, key, "Ограничения"), 0, 100, "Вес критерия");
    }
    result["rules"]["buildingChangeWeight"] = number(rules.value("buildingChangeWeight", Json(0)), 0, 100,
        "Штраф за переход между корпусами");
    validate_assignments(result);
    return result;
}

Json expand_catalog(const Json& catalog) {
    auto expanded = catalog;
    auto& courses = expanded.at("courses");
    Ids used_ids;
    for (const auto& course : courses) used_ids.insert(course.at("id").get<std::string>());
    std::unordered_map<std::string, const Json*> plans;
    for (const auto& plan : catalog.at("templates")) plans.emplace(plan.at("id").get<std::string>(), &plan);
    std::string missing;
    std::size_t missing_count = 0;
    for (const auto& group : catalog.at("groups")) {
        if (group.at("templateId").is_null()) continue;
        const auto group_id = group.at("id").get<std::string>();
        const auto& assignments = group.at("teacherAssignments");
        const auto& plan = *plans.at(group.at("templateId").get<std::string>());
        for (const auto& subject : plan.at("subjects")) {
            if (subject.at("year") != group.at("year")) continue;
            const auto subject_id = subject.at("id").get<std::string>();
            const auto teacher = assignments.find(subject_id);
            if (teacher == assignments.end()) {
                if (++missing_count <= 5) {
                    if (!missing.empty()) missing += ", ";
                    missing += group.at("name").get<std::string>() + " — " + subject.at("name").get<std::string>();
                }
                continue;
            }
            if (courses.size() >= 1500) invalid("Учебная нагрузка", "максимум 1500 позиций с учётом шаблонов");
            auto id = "plan-" + std::to_string(group_id.size()) + "-" + group_id + "-" + subject_id;
            while (!used_ids.insert(id).second) id += "_";
            courses.push_back({
                {"id", id}, {"name", subject.at("name")}, {"teacherId", *teacher},
                {"groupIds", Json::array({group_id})}, {"roomType", subject.at("roomType")},
                {"sessions", subject.at("sessions")}, {"maxPerDay", subject.at("maxPerDay")},
            });
        }
    }
    if (missing_count > 0) {
        if (missing_count > 5) missing += " и ещё " + std::to_string(missing_count - 5);
        invalid("Назначьте преподавателей в разделе «Учебные шаблоны»", missing);
    }
    return expanded;
}

Json demo_catalog() {
    Json slots = Json::array();
    for (int day = 1; day <= 5; ++day) {
        constexpr const char* starts[]{"09:00", "10:45", "12:40", "14:25", "16:10"};
        constexpr const char* ends[]{"10:30", "12:15", "14:10", "15:55", "17:40"};
        for (int slot = 0; slot < 5; ++slot) {
            slots.push_back({{"id", "d" + std::to_string(day) + "p" + std::to_string(slot + 1)},
                             {"day", day}, {"start", starts[slot]}, {"end", ends[slot]}});
        }
    }
    auto demo = Json::parse(R"json({
        "groups": [
            {"id":"pi21","name":"ПИ-21","size":28},
            {"id":"is22","name":"ИС-22","size":25},
            {"id":"pm11","name":"ПМ-11","size":22}
        ],
        "rooms": [
            {"id":"a101","name":"А-101","capacity":84,"type":"Лекционная","availableSlots":null},
            {"id":"b204","name":"Б-204","capacity":36,"type":"Семинарская","availableSlots":null},
            {"id":"b305","name":"Б-305","capacity":32,"type":"Компьютерная","availableSlots":null},
            {"id":"v406","name":"В-406","capacity":30,"type":"Семинарская","availableSlots":null}
        ],
        "teachers": [
            {"id":"petrova","name":"Анна Петрова","login":"petrova","availableSlots":null},
            {"id":"volkov","name":"Илья Волков","login":"volkov","availableSlots":null},
            {"id":"sokolova","name":"Мария Соколова","login":"sokolova","availableSlots":null},
            {"id":"kim","name":"Алексей Ким","login":"kim","availableSlots":null}
        ],
        "courses": [
            {"id":"algo","name":"Алгоритмы и структуры данных","teacherId":"petrova","groupIds":["pi21","is22"],"roomType":"Лекционная","sessions":2,"maxPerDay":1},
            {"id":"pract","name":"Практикум по алгоритмам","teacherId":"petrova","groupIds":["pi21"],"roomType":"Компьютерная","sessions":2,"maxPerDay":1},
            {"id":"database","name":"Базы данных","teacherId":"volkov","groupIds":["is22"],"roomType":"Компьютерная","sessions":3,"maxPerDay":1},
            {"id":"prob","name":"Теория вероятностей","teacherId":"sokolova","groupIds":["pm11"],"roomType":"Семинарская","sessions":3,"maxPerDay":1},
            {"id":"discrete","name":"Дискретная математика","teacherId":"sokolova","groupIds":["pi21"],"roomType":"","sessions":2,"maxPerDay":1},
            {"id":"eng","name":"Академический английский","teacherId":"kim","groupIds":["is22"],"roomType":"Семинарская","sessions":2,"maxPerDay":1},
            {"id":"engpm","name":"Академический английский","teacherId":"kim","groupIds":["pm11"],"roomType":"Семинарская","sessions":2,"maxPerDay":1},
            {"id":"num","name":"Численные методы","teacherId":"volkov","groupIds":["pm11"],"roomType":"Компьютерная","sessions":2,"maxPerDay":1}
        ],
        "rules":{"groupMaxPerDay":4,"teacherMaxPerDay":4,"groupGapWeight":5,"teacherGapWeight":3,"balanceWeight":4,"lateWeight":1}
    })json");
    demo["slots"] = std::move(slots);
    return validate_catalog(std::move(demo));
}
}  // namespace timetable

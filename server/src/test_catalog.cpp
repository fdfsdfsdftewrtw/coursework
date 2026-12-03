#include "timetable.hpp"

#include <algorithm>
#include <array>
#include <map>
#include <numeric>
#include <random>
#include <set>
#include <stdexcept>
#include <string_view>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace timetable {
namespace {

struct Profile {
    int pairs;
    std::string_view name;
};

struct Curriculum {
    std::string_view id;
    std::string_view name;
    std::string_view code;
    std::string_view special_room;
    std::array<int, 6> subject_rooms;
    std::array<std::array<std::string_view, 6>, 4> subjects;
    std::string_view shared_lecture;
    std::string_view elective;
};

constexpr Curriculum software{
    "software", "Программная инженерия", "ПИ", "Лаборатория",
    {3, 1, 2, 3, 3, 1}, {{
        {"Математический анализ", "Основы программирования", "Физический практикум",
         "Дискретная математика", "Академический английский", "Введение в алгоритмы"},
        {"Линейная алгебра", "Объектно-ориентированное программирование", "Архитектура компьютеров",
         "Теория вероятностей", "Английский для ИТ", "Алгоритмы и структуры данных"},
        {"Методы оптимизации", "Базы данных", "Компьютерные сети",
         "Тестирование программ", "Управление проектами", "Веб-разработка"},
        {"Исследование операций", "Распределённые системы", "Информационная безопасность",
         "Качество программного обеспечения", "Предпринимательство в ИТ", "Проектирование программных систем"}
    }}, "Архитектура цифровых решений · общая лекция", "Практикум по командной разработке"};

constexpr Curriculum engineering{
    "engineering", "Автоматизация и электроника", "АСУ", "Лаборатория",
    {3, 1, 2, 2, 3, 2}, {{
        {"Высшая математика", "Инженерная графика", "Физика",
         "Электротехника", "Технический английский", "Материаловедение"},
        {"Дифференциальные уравнения", "Системы автоматизированного проектирования", "Электроника",
         "Измерительная техника", "Теория вероятностей", "Механика"},
        {"Теория автоматического управления", "Моделирование систем", "Микроконтроллеры",
         "Промышленные сети", "Метрология", "Силовая электроника"},
        {"Оптимальное управление", "Цифровые двойники", "Робототехника",
         "Проектирование систем управления", "Надёжность оборудования", "Промышленная автоматизация"}
    }}, "Современные инженерные системы · общая лекция", "Инженерный проектный семинар"};

constexpr Curriculum languages{
    "languages", "Лингвистика и перевод", "ЛГ", "Лингафонная",
    {3, 2, 3, 3, 1, 2}, {{
        {"Введение в языкознание", "Практическая фонетика", "История культуры",
         "Грамматика первого иностранного языка", "Цифровая грамотность", "Практика устной речи"},
        {"Лексикология", "Аудирование и разговорная практика", "Межкультурная коммуникация",
         "Теоретическая грамматика", "Корпусная лингвистика", "Второй иностранный язык"},
        {"Теория перевода", "Устный последовательный перевод", "Стилистика",
         "Литература изучаемого языка", "Переводческие технологии", "Практика второго иностранного языка"},
        {"Профессиональная этика переводчика", "Синхронный перевод", "Редактирование перевода",
         "Лингвистический анализ текста", "Локализация программ", "Деловая коммуникация"}
    }}, "Язык и межкультурная коммуникация · общая лекция", "Переводческий клуб"};

constexpr Curriculum history{
    "history", "История и культурология", "ИК", "Семинарская",
    {3, 3, 3, 3, 1, 3}, {{
        {"История древнего мира", "Введение в культурологию", "История России",
         "Основы права", "Информационные ресурсы историка", "Академическое письмо"},
        {"История Средних веков", "История искусства", "Источниковедение",
         "История политических учений", "Цифровые архивы", "Иностранный язык"},
        {"Новая история", "Музееведение", "Историческая антропология",
         "Культура повседневности", "Цифровые гуманитарные исследования", "Историография"},
        {"Новейшая история", "Охрана культурного наследия", "Публичная история",
         "Методика преподавания истории", "Визуализация исторических данных", "Исследовательский семинар"}
    }}, "История и современное общество · общая лекция", "Семинар по историческим источникам"};

constexpr Curriculum economics{
    "economics", "Экономика и аналитика", "ЭК", "Семинарская",
    {3, 1, 3, 3, 1, 3}, {{
        {"Микроэкономика", "Информатика", "Математика для экономистов",
         "Экономическая история", "Анализ данных в таблицах", "Иностранный язык"},
        {"Макроэкономика", "Эконометрика", "Бухгалтерский учёт",
         "Теория вероятностей", "Базы экономических данных", "Финансовая грамотность"},
        {"Финансы организаций", "Бизнес-аналитика", "Международная экономика",
         "Маркетинг", "Моделирование экономических процессов", "Управление проектами"},
        {"Инвестиционный анализ", "Прогнозирование временных рядов", "Стратегический менеджмент",
         "Экономика инноваций", "Прикладная эконометрика", "Исследовательский семинар"}
    }}, "Современная экономика · общая лекция", "Кейс-семинар по бизнес-аналитике"};

Profile profile_for(const std::string& profile) {
    if (profile == "small") return {2, "Небольшой факультет"};
    if (profile == "medium") return {6, "Факультет"};
    if (profile == "large") return {15, "Университет"};
    throw std::invalid_argument("Неизвестный масштаб тестового набора.");
}

std::vector<const Curriculum*> curricula_for(const std::string& scenario) {
    if (scenario == "balanced") return {&software, &economics, &languages};
    if (scenario == "technical") return {&software, &engineering};
    if (scenario == "humanities") return {&languages, &history};
    throw std::invalid_argument("Неизвестный учебный сценарий тестового набора.");
}

std::string scenario_name(const std::string& scenario) {
    if (scenario == "technical") return "Технические направления";
    if (scenario == "humanities") return "Гуманитарные направления";
    return "Смешанные направления";
}

std::string slot_id(int day, int period) {
    return "d" + std::to_string(day) + "p" + std::to_string(period + 1);
}

std::string subject_id(int year, int subject) {
    return "y" + std::to_string(year) + "s" + std::to_string(subject + 1);
}

Json availability(const Json& slots, const std::unordered_set<std::string>& required,
                  unsigned int percent, std::mt19937& random) {
    Json result = Json::array();
    for (const auto& slot : slots) {
        const auto id = slot.at("id").get<std::string>();
        if (required.contains(id) || random() % 100 < percent) result.push_back(id);
    }
    return result;
}

template<std::size_t Size>
void shuffle(std::array<int, Size>& values, std::mt19937& random) {
    for (std::size_t end = values.size(); end > 1; --end) {
        std::swap(values[end - 1], values[random() % end]);
    }
}

void check_witness(const Json& catalog, const Json& witness) {
    const auto indexed = [](const Json& rows) {
        std::unordered_map<std::string, const Json*> result;
        for (const auto& row : rows) result.emplace(row.at("id").get<std::string>(), &row);
        return result;
    };
    const auto courses = indexed(catalog.at("courses"));
    const auto groups = indexed(catalog.at("groups"));
    const auto rooms = indexed(catalog.at("rooms"));
    const auto teachers = indexed(catalog.at("teachers"));
    const auto slots = indexed(catalog.at("slots"));
    std::set<std::pair<std::string, std::string>> occupied;
    std::map<std::pair<std::string, int>, int> daily;
    std::unordered_map<std::string, int> sessions;
    const auto require = [](bool valid) {
        if (!valid) throw std::logic_error("Тестовый набор не прошёл проверку допустимого расписания.");
    };
    for (const auto& entry : witness) {
        const auto course_id = entry.at("courseId").get<std::string>();
        const auto slot_id = entry.at("slotId").get<std::string>();
        const auto room_id = entry.at("roomId").get<std::string>();
        const auto& course = *courses.at(course_id);
        const auto& room = *rooms.at(room_id);
        const auto teacher_id = course.at("teacherId").get<std::string>();
        const auto& teacher = *teachers.at(teacher_id);
        const auto day = slots.at(slot_id)->at("day").get<int>();
        const auto claim = [&](const std::string& resource, int maximum) {
            require(occupied.emplace(resource, slot_id).second);
            const auto count = ++daily[{resource, day}];
            require(maximum == 0 || count <= maximum);
        };
        claim("room:" + room_id, 0);
        claim("teacher:" + teacher_id, catalog.at("rules").at("teacherMaxPerDay").get<int>());
        claim("course:" + course_id, course.at("maxPerDay").get<int>());
        int seats = 0;
        for (const auto& participant : course.at("groupIds")) {
            const auto id = participant.get<std::string>();
            seats += groups.at(id)->at("size").get<int>();
            claim("group:" + id, catalog.at("rules").at("groupMaxPerDay").get<int>());
        }
        require(room.at("capacity").get<int>() >= seats);
        require(course.at("roomType") == "" || course.at("roomType") == room.at("type"));
        for (const auto* resource : {&room, &teacher}) {
            const auto& open = resource->at("availableSlots");
            require(open.is_null() || std::find(open.begin(), open.end(), Json(slot_id)) != open.end());
        }
        ++sessions[course_id];
    }
    for (const auto& [id, course] : courses) require(sessions[id] == course->at("sessions").get<int>());
}

}  // namespace

Json test_catalog(const std::string& profile_name, std::uint32_t seed, bool impossible,
                  const std::string& scenario) {
    const auto profile = profile_for(profile_name);
    const auto curricula = curricula_for(scenario);
    std::mt19937 random(seed);
    Json catalog = {{"slots", Json::array()}, {"groups", Json::array()},
                    {"rooms", Json::array()}, {"teachers", Json::array()},
                    {"courses", Json::array()}, {"templates", Json::array()},
                    {"rules", {{"groupMaxPerDay", 3 + random() % 2}, {"teacherMaxPerDay", 4 + random() % 2},
                               {"groupGapWeight", 5 + random() % 7}, {"teacherGapWeight", 3 + random() % 7},
                               {"balanceWeight", 2 + random() % 5}, {"lateWeight", 1 + random() % 4},
                               {"buildingChangeWeight", 2 + random() % 6}}}};
    constexpr std::array starts{"08:30", "10:15", "12:15", "14:00", "15:45", "17:30"};
    constexpr std::array ends{"10:00", "11:45", "13:45", "15:30", "17:15", "19:00"};
    for (int day = 1; day <= 6; ++day) {
        for (int period = 0; period < 6; ++period) {
            catalog["slots"].push_back({{"id", slot_id(day, period)}, {"day", day},
                                         {"start", starts[period]}, {"end", ends[period]}});
        }
    }

    constexpr std::array room_types{"Лекционная", "Компьютерная", "Лаборатория", "Семинарская"};
    constexpr std::array buildings{
        "Главный корпус", "Инженерный корпус", "Гуманитарный корпус", "Учебный корпус № 4"};
    constexpr std::array teacher_names{
        "Анна Петрова", "Илья Волков", "Мария Соколова", "Алексей Ким",
        "Ольга Морозова", "Дмитрий Орлов", "Елена Кузнецова", "Сергей Лебедев",
        "Наталья Романова", "Андрей Захаров", "Ирина Смирнова", "Павел Новиков",
        "Татьяна Васильева", "Михаил Фёдоров", "Юлия Белова", "Артём Николаев",
        "Светлана Павлова", "Виктор Семёнов", "Дарья Попова", "Константин Егоров",
        "Анастасия Сергеева", "Фёдор Макаров", "Вера Андреева", "Борис Григорьев",
        "Людмила Титова", "Олег Соловьёв", "Ксения Алексеева", "Роман Ильин",
        "Алёна Гусева", "Евгений Тихонов", "Полина Крылова", "Георгий Анисимов",
        "Валентина Зайцева", "Денис Ковалёв", "Екатерина Медведева", "Игорь Ермаков",
        "Василиса Фомина", "Руслан Киселёв", "Галина Миронова", "Вадим Назаров",
        "Любовь Куликова", "Максим Антонов", "Зоя Сафонова", "Никита Борисов",
        "Лилия Савельева", "Степан Козлов", "Инна Осипова", "Владислав Панов",
        "Яна Виноградова", "Тимофей Сорокин", "Елизавета Фролова", "Григорий Белов",
        "Надежда Степанова", "Ярослав Давыдов", "Марина Жукова", "Анатолий Воробьёв",
        "Евгения Мельникова", "Всеволод Белов", "Галина Котова", "Иван Павлов"};
    static_assert(teacher_names.size() >= 15 * 4);
    constexpr std::array course_teacher{0, 1, 2, 0, 3, 1};

    for (const auto* curriculum : curricula) {
        Json subjects = Json::array();
        for (int year = 1; year <= 4; ++year) {
            for (int subject = 0; subject < 6; ++subject) {
                const int room = curriculum->subject_rooms[subject];
                const auto type = room == 2 ? curriculum->special_room : std::string_view(room_types[room]);
                subjects.push_back({{"id", subject_id(year, subject)},
                    {"name", curriculum->subjects[year - 1][subject]}, {"year", year},
                    {"sessions", 1 + (random() % 100 < 65 ? 1 : 0)}, {"maxPerDay", 1}, {"roomType", type}});
            }
        }
        catalog["templates"].push_back({{"id", curriculum->id}, {"name", curriculum->name},
                                         {"subjects", std::move(subjects)}});
    }

    const int curriculum_offset = static_cast<int>(random() % curricula.size());
    Json witness = Json::array();
    for (int pair = 0; pair < profile.pairs; ++pair) {
        const int curriculum_index = (pair + curriculum_offset) % static_cast<int>(curricula.size());
        const auto& curriculum = *curricula[curriculum_index];
        const auto& subjects = catalog["templates"][curriculum_index]["subjects"];
        const auto prefix = "p" + std::to_string(pair + 1);
        const int year = 1 + static_cast<int>((random() + pair) % 4);
        const std::array sizes{16 + static_cast<int>(random() % 23), 16 + static_cast<int>(random() % 23)};
        const int start_offset = static_cast<int>(random() % 2);
        std::array days{1, 2, 3, 4, 5, 6};
        std::array teacher_order{0, 1, 2, 3};
        shuffle(days, random);
        shuffle(teacher_order, random);
        std::array<std::unordered_set<std::string>, 4> teacher_required;
        std::array<std::unordered_set<std::string>, 4> room_required;
        const auto teacher_id = [&](int role) {
            return prefix + "t" + std::to_string(teacher_order[role] + 1);
        };

        for (int group = 0; group < 2; ++group) {
            Json assignments = Json::object();
            for (int subject = 0; subject < 6; ++subject) {
                assignments[subject_id(year, subject)] = teacher_id(course_teacher[subject]);
            }
            catalog["groups"].push_back({
                {"id", prefix + "g" + std::to_string(group + 1)},
                {"name", std::string(curriculum.code) + "-" + std::to_string(year) +
                          std::to_string(pair * 2 + group + 1)},
                {"size", sizes[group]}, {"year", year}, {"templateId", curriculum.id},
                {"teacherAssignments", std::move(assignments)}});
        }
        const auto teacher_name_offset = static_cast<int>(seed % teacher_names.size());
        for (int teacher = 0; teacher < 4; ++teacher) {
            const int index = pair * 4 + teacher;
            catalog["teachers"].push_back({{"id", prefix + "t" + std::to_string(teacher + 1)},
                {"name", teacher_names[(index + teacher_name_offset) % teacher_names.size()]},
                {"login", "test_teacher_" + std::to_string(index + 1)}, {"availableSlots", nullptr}});
        }
        const int home_building = static_cast<int>(random() % buildings.size());
        for (int room = 0; room < 4; ++room) {
            const int building = (home_building + (room == 1 || room == 2 ? 1 : 0)) % buildings.size();
            const int capacity = room == 0 ? sizes[0] + sizes[1] + 5 + random() % 30
                                          : std::max(sizes[0], sizes[1]) + random() % 15;
            const auto type = room == 2 ? curriculum.special_room : std::string_view(room_types[room]);
            catalog["rooms"].push_back({{"id", prefix + "r" + std::to_string(room + 1)},
                {"name", std::string("Ауд. ") + std::to_string(100 + pair * 4 + room + 1)},
                {"capacity", capacity}, {"type", type}, {"building", buildings[building]},
                {"availableSlots", nullptr}});
        }

        const auto record_witness = [&](const std::string& course, int logical_day, int period,
                                        int teacher_role, int room) {
            const auto slot = slot_id(days[logical_day], period + start_offset);
            teacher_required[teacher_order[teacher_role]].insert(slot);
            room_required[room].insert(slot);
            witness.push_back({{"courseId", course}, {"slotId", slot},
                               {"roomId", prefix + "r" + std::to_string(room + 1)}});
        };
        const auto shared_id = prefix + "lecture";
        const int shared_sessions = 1 + static_cast<int>(random() % 2);
        catalog["courses"].push_back({{"id", shared_id}, {"name", curriculum.shared_lecture},
            {"teacherId", teacher_id(2)}, {"groupIds", Json::array({prefix + "g1", prefix + "g2"})},
            {"roomType", room_types[0]}, {"sessions", shared_sessions}, {"maxPerDay", 1}});
        record_witness(shared_id, 0, 0, 2, 0);
        if (shared_sessions == 2) record_witness(shared_id, 3, 0, 2, 0);

        for (int group = 0; group < 2; ++group) {
            const auto group_id = prefix + "g" + std::to_string(group + 1);
            for (int subject = 0; subject < 6; ++subject) {
                const auto& definition = subjects[(year - 1) * 6 + subject];
                const auto id = "plan-" + std::to_string(group_id.size()) + "-" + group_id + "-" +
                                subject_id(year, subject);
                const std::array logical_days{subject, (subject + 3) % 6};
                const int sessions = definition.at("sessions").get<int>();
                const int first_day = sessions == 1 ? static_cast<int>(random() % 2) : 0;
                for (int session = 0; session < sessions; ++session) {
                    const int day = logical_days[(first_day + session) % 2];
                    const bool shared_day = day == 0 || day == 3;
                    const int period = (shared_day ? 1 : 0) + group * 2 + (subject >= 3 ? 1 : 0);
                    record_witness(id, day, period, course_teacher[subject], curriculum.subject_rooms[subject]);
                }
            }
            if (random() % 100 < 55) {
                const auto id = prefix + "elective" + std::to_string(group + 1);
                const int teacher = static_cast<int>(random() % 4);
                catalog["courses"].push_back({{"id", id}, {"name", curriculum.elective},
                    {"teacherId", teacher_id(teacher)}, {"groupIds", Json::array({group_id})},
                    {"roomType", room_types[3]}, {"sessions", 1}, {"maxPerDay", 1}});
                record_witness(id, group == 0 ? 1 : 4, 4, teacher, 3);
            }
        }
        for (int resource = 0; resource < 4; ++resource) {
            catalog["teachers"][pair * 4 + resource]["availableSlots"] =
                availability(catalog.at("slots"), teacher_required[resource], 40 + random() % 41, random);
            catalog["rooms"][pair * 4 + resource]["availableSlots"] =
                availability(catalog.at("slots"), room_required[resource], 55 + random() % 36, random);
        }
    }
    catalog = validate_catalog(std::move(catalog));
    const auto expanded = expand_catalog(catalog);
    check_witness(expanded, witness);
    if (impossible) catalog["teachers"][0]["availableSlots"] = Json::array();

    std::set<std::string> used_buildings;
    for (const auto& room : catalog.at("rooms")) used_buildings.insert(room.at("building").get<std::string>());
    const auto sessions = std::accumulate(expanded.at("courses").begin(), expanded.at("courses").end(), 0,
        [](int total, const auto& course) { return total + course.at("sessions").template get<int>(); });
    Json summary = {{"profile", profile_name}, {"name", profile.name}, {"scenario", scenario},
                    {"scenarioName", scenario_name(scenario)}, {"seed", seed}, {"impossible", impossible},
                    {"guaranteedFeasible", !impossible}, {"groups", catalog.at("groups").size()},
                    {"teachers", catalog.at("teachers").size()}, {"rooms", catalog.at("rooms").size()},
                    {"templates", catalog.at("templates").size()}, {"manualCourses", catalog.at("courses").size()},
                    {"templateCourses", expanded.at("courses").size() - catalog.at("courses").size()},
                    {"courses", expanded.at("courses").size()}, {"sessions", sessions},
                    {"days", 6}, {"buildings", used_buildings.size()}};
    return {{"catalog", std::move(catalog)}, {"summary", std::move(summary)}};
}

}  // namespace timetable

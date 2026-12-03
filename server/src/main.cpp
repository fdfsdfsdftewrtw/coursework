#include <httplib.h>

#include "backend_support.hpp"

#include <algorithm>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <ctime>
#include <deque>
#include <filesystem>
#include <fstream>
#include <future>
#include <iomanip>
#include <iostream>
#include <limits>
#include <mutex>
#include <sstream>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

namespace timetable::backend {
namespace {

using Clock = std::chrono::steady_clock;
using Revision = std::int64_t;

class HttpError : public std::runtime_error {
public:
    HttpError(int status, const std::string& message)
        : std::runtime_error(message), status(status) {}

    const int status;
};

struct Options {
    std::string host = "127.0.0.1";
    int port = 8080;
    std::string database;
    std::string admin_password;
    bool demo = false;
    bool help = false;
};

#ifdef _WIN32
std::string utf8(std::wstring_view wide) {
    if (wide.empty()) {
        return {};
    }
    const auto length = static_cast<int>(wide.size());
    const int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide.data(), length,
                                         nullptr, 0, nullptr, nullptr);
    if (size == 0) {
        throw std::runtime_error("Недопустимый текст в настройках Windows.");
    }
    std::string result(static_cast<std::size_t>(size), '\0');
    if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide.data(), length,
                            result.data(), size, nullptr, nullptr) != size) {
        throw std::runtime_error("Не удалось прочитать настройки Windows.");
    }
    return result;
}
#endif

std::string env(const char* name) {
#ifdef _WIN32
    const auto key = std::string_view(name);
    const std::wstring wide(key.begin(), key.end());
    const wchar_t* value = _wgetenv(wide.c_str());
    return value ? utf8(value) : "";
#else
    const char* value = std::getenv(name);
    return value ? value : "";
#endif
}

std::string read_configuration_file(const std::string& path) {
    std::ifstream input(std::filesystem::u8path(path), std::ios::binary);
    if (!input) {
        throw std::runtime_error("Не удалось открыть файл настроек: " + path);
    }
    std::string value;
    for (char byte; input.get(byte);) {
        value.push_back(byte);
        if (value.size() > 16384) {
            throw std::runtime_error("Слишком большой файл настроек: " + path);
        }
    }
    if (!input.eof()) {
        throw std::runtime_error("Не удалось прочитать файл настроек: " + path);
    }
    if (value.starts_with("\xef\xbb\xbf")) {
        value.erase(0, 3);
    }
    if (const auto last = value.find_last_not_of("\r\n"); last != std::string::npos) {
        value.resize(last + 1);
    } else {
        value.clear();
    }
    if (value.empty() || value.find('\0') != std::string::npos) {
        throw std::runtime_error("Файл настроек пуст или содержит недопустимые данные: " + path);
    }
    return value;
}

Options parse_options(const std::vector<std::string>& arguments) {
    Options options;
    std::string password_file;
    std::string database_file;
    for (std::size_t index = 1; index < arguments.size(); ++index) {
        const auto& argument = arguments[index];
        if (argument == "--demo") {
            options.demo = true;
            continue;
        }
        if (argument == "--help" || argument == "-h") {
            options.help = true;
            return options;
        }
        if (argument != "--host" && argument != "--port" && argument != "--db-file" &&
            argument != "--admin-password-file") {
            throw std::runtime_error("Неизвестный параметр запуска: " + argument);
        }
        if (++index >= arguments.size() || arguments[index].starts_with("--")) {
            throw std::runtime_error("Для параметра требуется значение: " + argument);
        }
        const auto& value = arguments[index];
        if (argument == "--host") {
            options.host = value;
        } else if (argument == "--port") {
            const auto parsed = std::from_chars(value.data(), value.data() + value.size(), options.port);
            if (parsed.ec != std::errc{} || parsed.ptr != value.data() + value.size() ||
                options.port < 1 || options.port > 65535) {
                throw std::runtime_error("Порт должен быть целым числом от 1 до 65535.");
            }
        } else if (argument == "--db-file") {
            database_file = value;
        } else if (argument == "--admin-password-file") {
            password_file = value;
        }
    }

    options.database = database_file.empty() ? env("TIMETABLE_DB")
                                             : read_configuration_file(database_file);
    options.admin_password = password_file.empty() ? env("TIMETABLE_ADMIN_PASSWORD")
                                                   : read_configuration_file(password_file);
    if (options.demo && options.host == "localhost") {
        options.host = "127.0.0.1";
    }
    if (options.demo && options.host != "127.0.0.1" && options.host != "::1") {
        throw std::runtime_error("Демонстрационный режим доступен по локальному адресу.");
    }
    if (options.admin_password.empty() && options.demo) {
        options.admin_password = "demo-admin";
    }
    if (options.admin_password.empty() || options.admin_password.size() > 512) {
        throw std::runtime_error(
            "Задайте пароль администратора до 512 байт через TIMETABLE_ADMIN_PASSWORD "
            "или --admin-password-file.");
    }
    return options;
}

Json request_body(const httplib::Request& request) {
    auto data = Json::parse(request.body, nullptr, false);
    if (!data.is_object()) {
        throw HttpError(400, "Ожидается корректный JSON-объект.");
    }
    return data;
}

const Json& required(const Json& object, const char* key) {
    const auto value = object.find(key);
    if (value == object.end()) {
        throw HttpError(400, std::string("Укажите поле ") + key + ".");
    }
    return *value;
}

std::string bounded_string(const Json& value, const char* label, std::size_t limit) {
    if (!value.is_string()) {
        throw HttpError(400, std::string("Ожидается текстовое поле ") + label + ".");
    }
    const auto& string = value.get_ref<const std::string&>();
    if (string.empty() || string.size() > limit) {
        throw HttpError(400, std::string("Недопустимая длина поля ") + label + ".");
    }
    return string;
}

std::int64_t bounded_integer(const Json& value, const char* label,
                             std::int64_t minimum, std::int64_t maximum) {
    if (value.is_number_unsigned()) {
        const auto number = value.get<std::uint64_t>();
        if (number >= static_cast<std::uint64_t>(minimum) &&
            number <= static_cast<std::uint64_t>(maximum)) {
            return static_cast<std::int64_t>(number);
        }
    } else if (value.is_number_integer()) {
        const auto number = value.get<std::int64_t>();
        if (number >= minimum && number <= maximum) {
            return number;
        }
    }
    throw HttpError(400, std::string("Поле «") + label + "» должно быть целым числом от " +
                         std::to_string(minimum) + " до " + std::to_string(maximum) + ".");
}

void check_revision(const Json& state, const Json& request) {
    const auto expected = bounded_integer(required(request, "revision"), "версия данных", 1,
                                          std::numeric_limits<Revision>::max());
    if (state.at("revision") != expected) {
        throw HttpError(409, "Данные изменились. Обновите их и повторите операцию.");
    }
}

struct TestParameters {
    std::string profile;
    std::uint32_t seed;
    std::string scenario;
    bool impossible;
};

TestParameters test_parameters(const Json& data) {
    const auto profile = bounded_string(required(data, "profile"), "масштаб теста", 16);
    if (profile != "small" && profile != "medium" && profile != "large") {
        throw HttpError(400, "Выберите масштаб small, medium или large.");
    }
    const auto seed = static_cast<std::uint32_t>(bounded_integer(
        required(data, "seed"), "начальное число", 0, 2147483647));
    const auto scenario = bounded_string(data.value("scenario", Json("balanced")), "сценарий", 32);
    if (scenario != "balanced" && scenario != "technical" && scenario != "humanities") {
        throw HttpError(400, "Выберите сценарий balanced, technical или humanities.");
    }
    const auto impossible = data.value("impossible", Json(false));
    if (!impossible.is_boolean()) {
        throw HttpError(400, "Поле impossible должно быть true или false.");
    }
    return {profile, seed, scenario, impossible.get<bool>()};
}

template <typename Rows>
auto find_row(Rows& rows, const std::string& value, const char* key = "id") {
    return std::find_if(rows.begin(), rows.end(), [&](const Json& row) {
        return row.at(key) == value;
    });
}

std::string timestamp() {
    const auto now = std::chrono::system_clock::to_time_t(std::chrono::system_clock::now());
    std::tm utc{};
#ifdef _WIN32
    gmtime_s(&utc, &now);
#else
    gmtime_r(&now, &utc);
#endif
    std::ostringstream formatted;
    formatted << std::put_time(&utc, "%Y-%m-%dT%H:%M:%SZ");
    return formatted.str();
}

Json published_catalog(Json catalog) {
    catalog.erase("templates");
    for (auto& group : catalog.at("groups")) {
        group.erase("teacherAssignments");
    }
    for (auto& teacher : catalog.at("teachers")) {
        teacher = {{"id", teacher.at("id")}, {"name", teacher.at("name")}};
    }
    for (auto& room : catalog.at("rooms")) {
        room["availableSlots"] = nullptr;
    }
    return catalog;
}

void reply(httplib::Response& response, int status, const Json& body) {
    response.status = status;
    response.set_content(body.dump(), "application/json; charset=utf-8");
}

auto endpoint(auto handler, int success = 200) {
    return [handler = std::move(handler), success](const httplib::Request& request,
                                                   httplib::Response& response) {
        try {
            reply(response, success, handler(request));
        } catch (const HttpError& error) {
            reply(response, error.status, {{"error", error.what()}});
        } catch (const std::invalid_argument& error) {
            reply(response, 400, {{"error", error.what()}});
        } catch (const DatabaseError& error) {
            std::cerr << error.what() << '\n';
            reply(response, 503, {{"error", "База данных временно недоступна. Повторите операцию."}});
        } catch (const std::exception& error) {
            std::cerr << error.what() << '\n';
            reply(response, 500, {{"error", "Внутренняя ошибка сервера."}});
        }
    };
}

struct Session {
    std::string role;
    std::string teacher_id;
    std::string teacher_login;
    std::string credential;
    Clock::time_point expires;
};

struct LoginFailures {
    unsigned int count = 0;
    Clock::time_point expires;
};

struct Job {
    Revision revision;
    int alternatives;
    double seconds;
    Json catalog;
    bool test;
    std::string state = "running";
    Json result;
    std::string message;
};

class Application {
public:
    explicit Application(const Options& options)
        : database_(options.database), admin_password_(options.admin_password),
          demo_enabled_(options.demo) {
        auto catalog = demo_catalog();
        if (demo_enabled_) {
            for (const auto& teacher : catalog.at("teachers")) {
                demo_teachers_.emplace(teacher.at("id").get<std::string>(),
                                       teacher.at("login").get<std::string>());
            }
        } else {
            for (const auto* collection : {"teachers", "groups", "rooms", "courses"}) {
                catalog[collection] = Json::array();
            }
        }
        database_.initialize({{"schema", 1}, {"revision", 1}, {"demo", demo_enabled_},
                              {"catalog", validate_catalog(std::move(catalog))},
                              {"codes", Json::object()}, {"published", nullptr}});
        const auto state = database_.read().payload;
        if (state.at("schema") != 1 || !state.at("revision").is_number_integer() ||
            !state.at("demo").is_boolean() || !state.at("codes").is_object() ||
            (!state.at("published").is_object() && !state.at("published").is_null())) {
            throw std::runtime_error("Неизвестный формат состояния в PostgreSQL.");
        }
        validate_catalog(state.at("catalog"));
    }

    void routes(httplib::Server& server) {
        server.Get("/api/health", endpoint([this](const auto&) {
            const std::scoped_lock lock(mutex_);
            database_.ping();
            return Json{{"status", "ok"}};
        }));
        server.Post("/api/login", endpoint([this](const auto& request) { return login(request); }));
        server.Post("/api/logout", endpoint([this](const auto& request) { return logout(request); }));
        server.Get("/api/schedule", endpoint([this](const auto&) { return schedule(); }));
        server.Get("/api/teacher/me", endpoint([this](const auto& request) {
            return teacher_profile(request);
        }));
        server.Put("/api/teacher/availability", endpoint([this](const auto& request) {
            return update_availability(request);
        }));
        server.Get("/api/admin/catalog", endpoint([this](const auto& request) {
            return catalog(request);
        }));
        server.Put("/api/admin/catalog", endpoint([this](const auto& request) {
            return update_catalog(request);
        }));
        server.Post(R"(/api/admin/teachers/([A-Za-z0-9_-]+)/code)", endpoint([this](const auto& request) {
            return issue_code(request);
        }));
        server.Post("/api/admin/generate", endpoint([this](const auto& request) {
            return generate(request);
        }, 202));
        server.Post("/api/admin/test/generate", endpoint([this](const auto& request) {
            return generate_test(request);
        }, 202));
        server.Post("/api/admin/test/load", endpoint([this](const auto& request) {
            return load_test(request);
        }));
        server.Get(R"(/api/admin/jobs/([0-9a-f]{64}))", endpoint([this](const auto& request) {
            return job_status(request);
        }));
        server.Post(R"(/api/admin/jobs/([0-9a-f]{64})/publish)", endpoint([this](const auto& request) {
            return publish(request);
        }));
    }

private:
    static std::string token(const httplib::Request& request) {
        const auto authorization = request.get_header_value("Authorization");
        constexpr std::string_view prefix = "Bearer ";
        if (authorization.size() != prefix.size() + 64 || !authorization.starts_with(prefix)) {
            return {};
        }
        return authorization.substr(prefix.size());
    }

    const Session& authorize(const httplib::Request& request, std::string_view role) {
        const auto session = sessions_.find(token(request));
        if (session == sessions_.end() || session->second.expires <= Clock::now()) {
            if (session != sessions_.end()) {
                sessions_.erase(session);
            }
            throw HttpError(401, "Войдите в систему.");
        }
        if (session->second.role != role) {
            throw HttpError(403, "У этой учётной записи нет доступа к операции.");
        }
        return session->second;
    }

    Json login(const httplib::Request& request) {
        const auto data = request_body(request);
        const auto login = bounded_string(required(data, "login"), "логин", 64);
        const auto password = bounded_string(required(data, "password"), "пароль", 512);
        const std::scoped_lock lock(mutex_);
        const auto now = Clock::now();

        std::erase_if(failed_logins_, [&](const auto& item) { return item.second.expires <= now; });
        const auto failures = failed_logins_.find(request.remote_addr);
        if (failures != failed_logins_.end() && failures->second.count >= 20) {
            throw HttpError(429, "Слишком много попыток входа. Подождите одну минуту.");
        }

        std::string teacher_id;
        std::string name;
        std::string role;
        std::string credential;
        if (login == "admin") {
            if (equal_secret(password, admin_password_)) {
                role = "admin";
                name = "Администратор";
            }
        } else {
            const auto state = database_.read().payload;
            const auto& teachers = state.at("catalog").at("teachers");
            const auto teacher = find_row(teachers, login, "login");
            if (teacher != teachers.end()) {
                teacher_id = teacher->at("id").get<std::string>();
                const auto& codes = state.at("codes");
                const auto code = codes.find(teacher_id);
                const auto demo_teacher = demo_teachers_.find(teacher_id);
                const bool demo_fallback = demo_enabled_ && state.at("demo") == true &&
                    demo_teacher != demo_teachers_.end() && demo_teacher->second == login;
                if (code != codes.end()) {
                    credential = code->get<std::string>();
                }
                const bool valid = code == codes.end()
                    ? demo_fallback && equal_secret(password, "demo-teacher")
                    : equal_secret(hash_access_code(password), credential);
                if (valid) {
                    role = "teacher";
                    name = teacher->at("name").get<std::string>();
                }
            }
        }

        if (role.empty()) {
            if (failed_logins_.size() < 2048 || failures != failed_logins_.end()) {
                auto record = failed_logins_.try_emplace(
                    request.remote_addr, LoginFailures{0, now + std::chrono::minutes(1)}).first;
                ++record->second.count;
            }
            throw HttpError(401, "Проверьте логин и пароль.");
        }
        failed_logins_.erase(request.remote_addr);
        std::erase_if(sessions_, [&](const auto& item) { return item.second.expires <= now; });
        if (sessions_.size() >= 10000) {
            throw HttpError(503, "Достигнут предел активных сеансов. Повторите вход позже.");
        }

        auto access = random_token();
        while (sessions_.contains(access)) {
            access = random_token();
        }
        sessions_.emplace(access, Session{role, teacher_id, login, credential,
                                          now + std::chrono::hours(12)});
        Json result = {{"token", access}, {"role", role}, {"name", name}};
        if (role == "teacher") {
            result["teacherId"] = teacher_id;
        }
        return result;
    }

    Json logout(const httplib::Request& request) {
        const std::scoped_lock lock(mutex_);
        sessions_.erase(token(request));
        return Json::object();
    }

    Json schedule() {
        const std::scoped_lock lock(mutex_);
        const auto state = database_.read().payload;
        auto published = state.at("published");
        if (!published.is_null()) {
            published["catalog"] = published_catalog(std::move(published.at("catalog")));
        }
        const auto& catalog = published.is_null() ? state.at("catalog") : published.at("catalog");
        auto groups = Json::array();
        for (const auto& group : catalog.at("groups")) {
            groups.push_back({{"id", group.at("id")}, {"name", group.at("name")}});
        }
        const bool stale = !published.is_null() && published.at("revision") != state.at("revision");
        return {{"published", published}, {"groups", std::move(groups)}, {"stale", stale}};
    }

    static Json profile(const Json& state, const Session& session) {
        const auto& catalog = state.at("catalog");
        const auto& teachers = catalog.at("teachers");
        const auto teacher = find_row(teachers, session.teacher_id);
        if (teacher == teachers.end() || teacher->at("login") != session.teacher_login ||
            state.at("codes").value(session.teacher_id, std::string{}) != session.credential) {
            throw HttpError(401, "Учётная запись изменилась. Войдите в систему снова.");
        }
        return {{"teacher", *teacher}, {"slots", catalog.at("slots")}, {"revision", state.at("revision")}};
    }

    Json teacher_profile(const httplib::Request& request) {
        const std::scoped_lock lock(mutex_);
        const auto& session = authorize(request, "teacher");
        return profile(database_.read().payload, session);
    }

    Json update_availability(const httplib::Request& request) {
        const auto data = request_body(request);
        const auto& availability = required(data, "availableSlots");
        const std::scoped_lock lock(mutex_);
        const auto& session = authorize(request, "teacher");
        auto snapshot = database_.read();
        auto& state = snapshot.payload;
        profile(state, session);
        check_revision(state, data);
        auto updated = state.at("catalog");
        auto& teachers = updated.at("teachers");
        const auto teacher = find_row(teachers, session.teacher_id);
        (*teacher)["availableSlots"] = availability;
        updated = validate_catalog(std::move(updated));
        if (updated != state.at("catalog")) {
            state["catalog"] = std::move(updated);
            state["revision"] = state.at("revision").get<Revision>() + 1;
            database_.write(snapshot);
        }
        return profile(state, session);
    }

    Json catalog(const httplib::Request& request) {
        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        const auto state = database_.read().payload;
        return {{"catalog", validate_catalog(state.at("catalog"))}, {"revision", state.at("revision")}};
    }

    Json update_catalog(const httplib::Request& request) {
        const auto data = request_body(request);
        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        auto snapshot = database_.read();
        auto& state = snapshot.payload;
        check_revision(state, data);
        auto updated = validate_catalog(required(data, "catalog"));

        if (updated != state.at("catalog")) {
            const auto& old_teachers = state.at("catalog").at("teachers");
            const auto& teachers = updated.at("teachers");
            std::vector<std::string> revoked;
            for (const auto& teacher : old_teachers) {
                const auto id = teacher.at("id").get<std::string>();
                const auto current = find_row(teachers, id);
                if (current == teachers.end() || current->at("login") != teacher.at("login")) {
                    state["codes"].erase(id);
                    revoked.push_back(id);
                }
            }

            state["catalog"] = std::move(updated);
            state["revision"] = state.at("revision").get<Revision>() + 1;
            database_.write(snapshot);
            std::erase_if(sessions_, [&](const auto& item) {
                return std::find(revoked.begin(), revoked.end(), item.second.teacher_id) != revoked.end();
            });
        }
        return {{"catalog", state.at("catalog")}, {"revision", state.at("revision")}};
    }

    Json issue_code(const httplib::Request& request) {
        const auto id = request.matches[1].str();
        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        auto snapshot = database_.read();
        const auto& teachers = snapshot.payload.at("catalog").at("teachers");
        if (find_row(teachers, id) == teachers.end()) {
            throw HttpError(404, "Преподаватель не найден.");
        }
        const auto code = random_token();
        snapshot.payload.at("codes")[id] = hash_access_code(code);
        database_.write(snapshot);
        std::erase_if(sessions_, [&](const auto& item) { return item.second.teacher_id == id; });
        return {{"code", code}};
    }

    Json generate(const httplib::Request& request) {
        const auto data = request_body(request);
        const auto alternatives = static_cast<int>(
            bounded_integer(required(data, "alternatives"), "число вариантов", 1, 5));
        const auto& seconds_value = required(data, "seconds");
        if (!seconds_value.is_number()) {
            throw HttpError(400, "Укажите время поиска от 1 до 300 секунд.");
        }
        const auto seconds = seconds_value.get<double>();
        if (!std::isfinite(seconds) || seconds < 1 || seconds > 300) {
            throw HttpError(400, "Укажите время поиска от 1 до 300 секунд.");
        }

        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        const auto state = database_.read().payload;
        check_revision(state, data);
        auto catalog = expand_catalog(validate_catalog(state.at("catalog")));
        if (catalog.at("courses").empty()) {
            throw HttpError(400, "Добавьте учебную нагрузку, чтобы составить расписание.");
        }
        return start_job(std::move(catalog), state.at("revision").get<Revision>(),
                         alternatives, seconds, false);
    }

    Json generate_test(const httplib::Request& request) {
        const auto data = request_body(request);
        const auto parameters = test_parameters(data);
        const auto alternatives = static_cast<int>(bounded_integer(
            required(data, "alternatives"), "число вариантов", 1, 5));
        const auto seconds = static_cast<double>(bounded_integer(
            required(data, "seconds"), "время поиска", 1, 300));

        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        auto test = test_catalog(parameters.profile, parameters.seed,
                                 parameters.impossible, parameters.scenario);
        auto response = start_job(expand_catalog(test.at("catalog")), 0, alternatives, seconds, true);
        response["summary"] = std::move(test.at("summary"));
        return response;
    }

    Json load_test(const httplib::Request& request) {
        const auto data = request_body(request);
        const auto& confirmation = required(data, "confirm");
        if (!confirmation.is_boolean() || !confirmation.get<bool>()) {
            throw HttpError(400, "Для замены рабочего набора требуется confirm: true.");
        }
        if (!required(data, "impossible").is_boolean()) {
            throw HttpError(400, "Поле impossible должно быть true или false.");
        }
        const auto parameters = test_parameters(data);

        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        auto snapshot = database_.read();
        auto& state = snapshot.payload;
        check_revision(state, data);
        if (!job_order_.empty() && jobs_.at(job_order_.back()).state == "running") {
            throw HttpError(409, "Дождитесь завершения текущего поиска перед заменой рабочего набора.");
        }
        auto test = test_catalog(parameters.profile, parameters.seed,
                                 parameters.impossible, parameters.scenario);
        auto codes = Json::object();
        auto credentials = Json::array();
        for (const auto& teacher : test.at("catalog").at("teachers")) {
            const auto id = teacher.at("id").get<std::string>();
            const auto password = random_token();
            codes[id] = hash_access_code(password);
            credentials.push_back({{"id", id}, {"name", teacher.at("name")},
                                   {"login", teacher.at("login")}, {"password", password}});
        }
        state["catalog"] = std::move(test.at("catalog"));
        state["codes"] = std::move(codes);
        state["published"] = nullptr;
        state["revision"] = state.at("revision").get<Revision>() + 1;
        database_.write(snapshot);
        std::erase_if(sessions_, [](const auto& item) { return item.second.role == "teacher"; });
        return {{"catalog", state.at("catalog")}, {"revision", state.at("revision")},
                {"summary", std::move(test.at("summary"))}, {"credentials", std::move(credentials)}};
    }

    // The caller owns mutex_ while registering and starting a job.
    Json start_job(Json catalog, Revision revision, int alternatives, double seconds, bool test) {
        if (!job_order_.empty()) {
            const auto& active_id = job_order_.back();
            const auto& active = jobs_.at(active_id);
            if (active.state == "running") {
                if (active.revision == revision && active.test == test &&
                    active.alternatives == alternatives && active.seconds == seconds &&
                    active.catalog == catalog) {
                    return {{"jobId", active_id}, {"catalog", active.catalog},
                            {"test", test}, {"reused", true}};
                }
                throw HttpError(409, "Предыдущий поиск ещё выполняется. Повторите после его завершения.");
            }
        }
        auto id = random_token();
        while (jobs_.contains(id)) {
            id = random_token();
        }
        jobs_.emplace(id, Job{revision, alternatives, seconds, catalog, test});
        job_order_.push_back(id);
        try {
            worker_ = std::async(std::launch::async, [this, id, catalog, alternatives, seconds] {
                run_job(id, catalog, alternatives, seconds);
            });
        } catch (...) {
            jobs_.erase(id);
            job_order_.pop_back();
            throw;
        }
        if (job_order_.size() > 8) {
            jobs_.erase(job_order_.front());
            job_order_.pop_front();
        }
        return {{"jobId", id}, {"catalog", std::move(catalog)}, {"test", test}};
    }

    void run_job(const std::string& id, const Json& catalog, int alternatives, double seconds) {
        try {
            auto result = solve(catalog, alternatives, seconds);
            const std::scoped_lock lock(mutex_);
            auto& job = jobs_.at(id);
            job.result = std::move(result);
            job.state = "done";
        } catch (const std::exception& error) {
            std::cerr << error.what() << '\n';
            const std::scoped_lock lock(mutex_);
            auto& job = jobs_.at(id);
            job.message = "Не удалось выполнить поиск расписания. Проверьте данные и повторите попытку.";
            job.state = "error";
        }
    }

    const Job& find_job(const std::string& id) const {
        const auto job = jobs_.find(id);
        if (job == jobs_.end()) {
            throw HttpError(404, "Задание не найдено. Запустите новый поиск.");
        }
        return job->second;
    }

    Json job_status(const httplib::Request& request) {
        const auto id = request.matches[1].str();
        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        const auto& job = find_job(id);
        const bool stale = !job.test && database_.read().payload.at("revision") != job.revision;
        Json response = {{"state", job.state}, {"revision", job.revision},
                         {"test", job.test}, {"stale", stale}};
        if (job.state == "done") {
            response["result"] = job.result;
        }
        if (job.state == "error") {
            response["message"] = job.message;
        }
        return response;
    }

    Json publish(const httplib::Request& request) {
        const auto id = request.matches[1].str();
        const auto data = request_body(request);
        const auto index = static_cast<std::size_t>(
            bounded_integer(required(data, "variantIndex"), "номер варианта", 0, 4));
        const std::scoped_lock lock(mutex_);
        authorize(request, "admin");
        const auto& job = find_job(id);
        if (job.test) {
            throw HttpError(409, "Тестовое расписание нельзя опубликовать.");
        }
        if (job.state != "done" || index >= job.result.at("variants").size()) {
            throw HttpError(409, "Этот вариант расписания недоступен.");
        }
        auto snapshot = database_.read();
        auto& state = snapshot.payload;
        if (state.at("revision") != job.revision) {
            throw HttpError(409, "Исходные данные изменились. Выполните новый поиск перед публикацией.");
        }
        auto& published = state.at("published");
        if (published.is_null() || published.at("jobId") != id || published.at("variantIndex") != index) {
            published = {{"catalog", published_catalog(job.catalog)},
                         {"variant", job.result.at("variants").at(index)},
                         {"publishedAt", timestamp()}, {"revision", job.revision},
                         {"jobId", id}, {"variantIndex", index}};
            database_.write(snapshot);
        }
        return {{"published", published}};
    }

    std::mutex mutex_;
    Database database_;
    std::string admin_password_;
    bool demo_enabled_;
    std::unordered_map<std::string, std::string> demo_teachers_;
    std::unordered_map<std::string, Session> sessions_;
    std::unordered_map<std::string, LoginFailures> failed_logins_;
    std::unordered_map<std::string, Job> jobs_;
    std::deque<std::string> job_order_;
    std::future<void> worker_;
};

void configure_http(httplib::Server& server) {
    server.set_read_timeout(10, 0);
    server.set_write_timeout(30, 0);
    server.set_payload_max_length(8 * 1024 * 1024);
    server.set_default_headers({
        {"X-Content-Type-Options", "nosniff"},
        {"Cache-Control", "no-store"}
    });
    server.set_error_handler([](const auto&, auto& response) {
        if (response.body.empty()) {
            const char* message = response.status == 404 ? "Метод API не найден." :
                                  response.status == 413 ? "Слишком большой запрос." :
                                                           "Не удалось обработать запрос.";
            reply(response, response.status, {{"error", message}});
        }
    });
}

}  // namespace
}  // namespace timetable::backend

static int run_server(const std::vector<std::string>& arguments) {
    using namespace timetable::backend;
    try {
        const auto options = parse_options(arguments);
        if (options.help) {
            std::cout << "timetable_server [--host HOST] [--port PORT] [--db-file PATH]\n"
                      << "                 [--admin-password-file PATH] [--demo]\n";
            return 0;
        }

        Application application(options);
        httplib::Server server;
        configure_http(server);
        application.routes(server);
        if (!server.bind_to_port(options.host, options.port)) {
            throw std::runtime_error("Не удалось открыть указанный сетевой адрес и порт.");
        }
        std::cout << "Сервер расписания запущен на " << options.host << ':' << options.port << std::endl;
        if (!server.listen_after_bind()) {
            throw std::runtime_error("Не удалось обслуживать HTTP-запросы.");
        }
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
    return 0;
}


#ifdef _WIN32
int wmain(int argc, wchar_t** argv) {
    SetConsoleOutputCP(CP_UTF8);
    std::vector<std::string> arguments;
    arguments.reserve(static_cast<std::size_t>(argc));
    try {
        for (int index = 0; index < argc; ++index) {
            arguments.push_back(timetable::backend::utf8(argv[index]));
        }
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
    return run_server(arguments);
}
#else
int main(int argc, char** argv) {
    return run_server(std::vector<std::string>(argv, argv + argc));
}
#endif

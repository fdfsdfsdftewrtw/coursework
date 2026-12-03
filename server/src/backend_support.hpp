#pragma once

#include "timetable.hpp"

#include <libpq-fe.h>

#include <array>
#include <cstdint>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <bcrypt.h>
#ifdef _MSC_VER
#pragma comment(lib, "bcrypt.lib")
#endif
#else
#include <openssl/evp.h>
#include <openssl/rand.h>
#endif

namespace timetable::backend {

inline std::string hex(const unsigned char* data, std::size_t length) {
    constexpr std::string_view digits = "0123456789abcdef";
    std::string result(length * 2, '0');
    for (std::size_t i = 0; i < length; ++i) {
        result[i * 2] = digits[data[i] >> 4];
        result[i * 2 + 1] = digits[data[i] & 15];
    }
    return result;
}

inline std::string random_token() {
    std::array<unsigned char, 32> bytes{};
#ifdef _WIN32
    if (BCryptGenRandom(nullptr, bytes.data(), static_cast<ULONG>(bytes.size()),
                        BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) {
#else
    if (RAND_bytes(bytes.data(), static_cast<int>(bytes.size())) != 1) {
#endif
        throw std::runtime_error("Не удалось получить случайные данные.");
    }
    return hex(bytes.data(), bytes.size());
}

inline std::string hash_access_code(const std::string& code) {
    std::array<unsigned char, 32> digest{};
#ifdef _WIN32
    BCRYPT_ALG_HANDLE algorithm = nullptr;
    if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) < 0) {
        throw std::runtime_error("Не удалось открыть SHA-256.");
    }
    const auto status = BCryptHash(
        algorithm, nullptr, 0,
        reinterpret_cast<PUCHAR>(const_cast<char*>(code.data())),
        static_cast<ULONG>(code.size()), digest.data(), static_cast<ULONG>(digest.size()));
    BCryptCloseAlgorithmProvider(algorithm, 0);
    if (status < 0) {
#else
    unsigned int size = 0;
    if (EVP_Digest(code.data(), code.size(), digest.data(), &size, EVP_sha256(), nullptr) != 1 ||
        size != digest.size()) {
#endif
        throw std::runtime_error("Не удалось вычислить SHA-256.");
    }
    return hex(digest.data(), digest.size());
}

inline bool equal_secret(std::string_view left, std::string_view right) {
    if (left.size() != right.size()) {
        return false;
    }
    unsigned char difference = 0;
    for (std::size_t i = 0; i < left.size(); ++i) {
        difference |= static_cast<unsigned char>(left[i] ^ right[i]);
    }
    return difference == 0;
}

class DatabaseError : public std::runtime_error {
public:
    using std::runtime_error::runtime_error;
};

struct Snapshot {
    Json payload;
    std::int64_t version;
};

class Database {
    using Connection = std::unique_ptr<PGconn, decltype(&PQfinish)>;
    using Result = std::unique_ptr<PGresult, decltype(&PQclear)>;

public:
    explicit Database(std::string conninfo) : conninfo_(std::move(conninfo)) {
        connect();
        command(R"SQL(
            CREATE TABLE IF NOT EXISTS public.timetable_state (
                singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
                version bigint NOT NULL CHECK (version > 0),
                payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object')
            )
        )SQL", PGRES_COMMAND_OK);
    }

    void initialize(const Json& payload) {
        const std::string serialized = payload.dump();
        const char* values[] = {serialized.c_str()};
        query(R"SQL(
            INSERT INTO public.timetable_state (version, payload) VALUES (1, $1::jsonb)
            ON CONFLICT (singleton) DO NOTHING
        )SQL", 1, values, PGRES_COMMAND_OK);
    }

    [[nodiscard]] Snapshot read() {
        auto result = command(
            "SELECT payload::text, version::text FROM public.timetable_state WHERE singleton",
            PGRES_TUPLES_OK);
        if (PQntuples(result.get()) != 1) {
            throw DatabaseError("В PostgreSQL отсутствует запись состояния.");
        }
        return {Json::parse(PQgetvalue(result.get(), 0, 0)),
                std::stoll(PQgetvalue(result.get(), 0, 1))};
    }

    void write(const Snapshot& snapshot) {
        const std::string serialized = snapshot.payload.dump();
        const std::string expected = std::to_string(snapshot.version);
        const char* values[] = {serialized.c_str(), expected.c_str()};
        auto result = query(R"SQL(
            UPDATE public.timetable_state
                SET payload = $1::jsonb, version = version + 1
                WHERE singleton AND version = $2::bigint
                RETURNING version
        )SQL", 2, values, PGRES_TUPLES_OK);
        if (PQntuples(result.get()) != 1) {
            throw DatabaseError("Состояние изменилось в PostgreSQL. Повторите операцию.");
        }
    }

    void ping() {
        command("SELECT 1", PGRES_TUPLES_OK);
    }

private:
    void connect() {
        connection_.reset();
        // Expanded dbname accepts a standard connection string or a PostgreSQL URI.
        const char* keys[] = {"connect_timeout", "dbname", "application_name", nullptr};
        const char* values[] = {"5", conninfo_.c_str(), "university_timetable", nullptr};
        Connection candidate(PQconnectdbParams(keys, values, 1), &PQfinish);
        if (!candidate) {
            throw DatabaseError("Не удалось создать соединение с PostgreSQL.");
        }
        if (PQstatus(candidate.get()) != CONNECTION_OK ||
            PQsetClientEncoding(candidate.get(), "UTF8") != 0) {
            throw DatabaseError(std::string("Не удалось подключиться к PostgreSQL. ") +
                                PQerrorMessage(candidate.get()));
        }
        const Result settings(PQexec(candidate.get(),
            "SET statement_timeout TO '10s'; SET lock_timeout TO '5s'"), &PQclear);
        check(candidate.get(), settings.get(), PGRES_COMMAND_OK);
        const Result lock(PQexec(candidate.get(),
            "SELECT pg_try_advisory_lock(1414090053, 1396918340)"), &PQclear);
        check(candidate.get(), lock.get(), PGRES_TUPLES_OK);
        if (std::string_view(PQgetvalue(lock.get(), 0, 0)) != "t") {
            throw DatabaseError("Другой сервер расписания уже использует эту базу PostgreSQL.");
        }
        connection_ = std::move(candidate);
    }

    Result command(const char* sql, ExecStatusType expected) {
        return query(sql, 0, nullptr, expected);
    }

    Result query(const char* sql, int count, const char* const* values, ExecStatusType expected) {
        if (!connection_ || PQstatus(connection_.get()) != CONNECTION_OK) {
            connect();
        }
        Result result(PQexecParams(connection_.get(), sql, count, nullptr, values, nullptr,
                                   nullptr, 0), &PQclear);
        check(connection_.get(), result.get(), expected);
        return result;
    }

    static void check(PGconn* connection, PGresult* result, ExecStatusType expected) {
        if (!result || PQresultStatus(result) != expected) {
            throw DatabaseError(std::string("Ошибка PostgreSQL. ") +
                                (result ? PQresultErrorMessage(result) : PQerrorMessage(connection)));
        }
    }

    std::string conninfo_;
    Connection connection_{nullptr, &PQfinish};
};

}  // namespace timetable::backend


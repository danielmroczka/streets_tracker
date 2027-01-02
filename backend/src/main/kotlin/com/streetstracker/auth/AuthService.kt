package com.streetstracker.auth

import org.slf4j.LoggerFactory
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.sql.Timestamp
import java.time.Instant
import java.time.temporal.ChronoUnit

enum class SupportedLanguage(val code: String) {
    EN("en"),
    PL("pl");

    companion object {
        fun fromCodeOrNull(raw: String?): SupportedLanguage? =
            entries.firstOrNull { it.code.equals(raw?.trim(), ignoreCase = true) }

        fun normalize(raw: String?): String =
            fromCodeOrNull(raw)?.code ?: EN.code
    }
}

enum class UserRole {
    USER,
    ADMIN;

    companion object {
        fun fromString(raw: String?): UserRole =
            entries.firstOrNull { it.name.equals(raw?.trim(), ignoreCase = true) } ?: USER
    }
}

data class UserDto(
    val id: Long,
    val username: String,
    val role: String,
    val enabled: Boolean,
    val createdAt: String,
    val lastLoginAt: String? = null,
    val activitiesCount: Long = 0L,
    val storageBytes: Long = 0L,
    val preferredLanguage: String = "en"
)

data class AuthResponseDto(
    val token: String,
    val user: UserDto
)

sealed interface AuthResult<out T> {
    data class Success<T>(val value: T) : AuthResult<T>
    data class Failure(val message: String, val statusCode: Int) : AuthResult<Nothing>
}

@Service
class AuthService(
    private val jdbcTemplate: JdbcTemplate
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val usernameRegex = Regex("^[a-zA-Z0-9._-]{3,32}$")
    private val sessionTtlDays = 30L

    fun register(rawUsername: String, password: String): AuthResult<AuthResponseDto> {
        val username = rawUsername.trim()
        validateCredentials(username, password)?.let { return it }

        val existing = jdbcTemplate.queryForObject(
            "SELECT COUNT(*) FROM users WHERE LOWER(username) = LOWER(?)",
            Int::class.java,
            username
        ) ?: 0
        if (existing > 0) {
            return AuthResult.Failure("Username is already taken", 409)
        }

        val totalUsers = jdbcTemplate.queryForObject("SELECT COUNT(*) FROM users", Int::class.java) ?: 0
        val role = if (totalUsers == 0) UserRole.ADMIN else UserRole.USER
        val passwordHash = PasswordHasher.hash(password)

        val user = jdbcTemplate.queryForObject(
            """
            INSERT INTO users (username, password_hash, role, enabled)
            VALUES (?, ?, ?, TRUE)
            RETURNING id, username, role, enabled, created_at
            """.trimIndent(),
            { rs, _ ->
                UserDto(
                    id = rs.getLong("id"),
                    username = rs.getString("username"),
                    role = rs.getString("role"),
                    enabled = rs.getBoolean("enabled"),
                    createdAt = rs.getTimestamp("created_at").toInstant().toString()
                )
            },
            username,
            passwordHash,
            role.name
        ) ?: return AuthResult.Failure("Failed to create user", 500)

        val token = createSession(user.id)
        log.info("User registered (id={} username={} role={})", user.id, user.username, user.role)
        return AuthResult.Success(AuthResponseDto(token = token, user = user))
    }

    fun login(rawUsername: String, password: String): AuthResult<AuthResponseDto> {
        val username = rawUsername.trim()
        if (username.isEmpty() || password.isEmpty()) {
            return AuthResult.Failure("Username and password are required", 400)
        }

        val row = jdbcTemplate.query(
            """
            SELECT id, username, password_hash, role, enabled, created_at, preferred_language
            FROM users
            WHERE LOWER(username) = LOWER(?)
            LIMIT 1
            """.trimIndent(),
            { rs, _ ->
                Triple(
                    UserDto(
                        id = rs.getLong("id"),
                        username = rs.getString("username"),
                        role = rs.getString("role"),
                        enabled = rs.getBoolean("enabled"),
                        createdAt = rs.getTimestamp("created_at").toInstant().toString(),
                        preferredLanguage = normalizeLanguage(rs.getString("preferred_language"))
                    ),
                    rs.getString("password_hash"),
                    rs.getBoolean("enabled")
                )
            },
            username
        ).firstOrNull()

        if (row == null || !PasswordHasher.verify(password, row.second)) {
            log.warn("Failed login attempt for username={}", username)
            return AuthResult.Failure("Invalid username or password", 401)
        }
        if (!row.third) {
            return AuthResult.Failure("Account is disabled", 403)
        }

        val token = createSession(row.first.id)
        log.info("User logged in (id={} username={} role={})", row.first.id, row.first.username, row.first.role)
        return AuthResult.Success(AuthResponseDto(token = token, user = row.first))
    }

    fun logout(token: String) {
        if (token.isBlank()) return
        val tokenHash = PasswordHasher.sha256Hex(token)
        jdbcTemplate.update("DELETE FROM user_sessions WHERE token_hash = ?", tokenHash)
    }

    fun findUserByToken(token: String): UserDto? {
        if (token.isBlank()) return null
        val tokenHash = PasswordHasher.sha256Hex(token)
        return runCatching {
            jdbcTemplate.query(
                """
                SELECT u.id, u.username, u.role, u.enabled, u.created_at, u.last_login_at, u.preferred_language,
                       COALESCE(a.cnt, 0) AS activities_count,
                       COALESCE(a.bytes, 0) AS storage_bytes
                FROM user_sessions s
                JOIN users u ON u.id = s.user_id
                LEFT JOIN (
                    SELECT user_id,
                           COUNT(*) AS cnt,
                           COALESCE(SUM(pg_column_size(act.*)), 0) AS bytes
                    FROM activities act
                    GROUP BY user_id
                ) a ON a.user_id = u.id
                WHERE s.token_hash = ?
                  AND s.expires_at > NOW()
                  AND u.enabled = TRUE
                LIMIT 1
                """.trimIndent(),
                { rs, _ ->
                    UserDto(
                        id = rs.getLong("id"),
                        username = rs.getString("username"),
                        role = rs.getString("role"),
                        enabled = rs.getBoolean("enabled"),
                        createdAt = rs.getTimestamp("created_at").toInstant().toString(),
                        lastLoginAt = rs.getTimestamp("last_login_at")?.toInstant()?.toString(),
                        activitiesCount = rs.getLong("activities_count"),
                        storageBytes = rs.getLong("storage_bytes"),
                        preferredLanguage = normalizeLanguage(rs.getString("preferred_language"))
                    )
                },
                tokenHash
            ).firstOrNull()
        }.getOrNull()
    }

    fun listUsers(): List<UserDto> = jdbcTemplate.query(
        """
        SELECT u.id, u.username, u.role, u.enabled, u.created_at, u.last_login_at, u.preferred_language,
               COALESCE(a.cnt, 0) AS activities_count,
               COALESCE(a.bytes, 0) AS storage_bytes
        FROM users u
        LEFT JOIN (
            SELECT user_id,
                   COUNT(*) AS cnt,
                   COALESCE(SUM(pg_column_size(act.*)), 0) AS bytes
            FROM activities act
            GROUP BY user_id
        ) a ON a.user_id = u.id
        ORDER BY u.id ASC
        """.trimIndent()
    ) { rs, _ ->
        UserDto(
            id = rs.getLong("id"),
            username = rs.getString("username"),
            role = rs.getString("role"),
            enabled = rs.getBoolean("enabled"),
            createdAt = rs.getTimestamp("created_at").toInstant().toString(),
            lastLoginAt = rs.getTimestamp("last_login_at")?.toInstant()?.toString(),
            activitiesCount = rs.getLong("activities_count"),
            storageBytes = rs.getLong("storage_bytes"),
            preferredLanguage = rs.getString("preferred_language") ?: "en"
        )
    }

    fun createUserByAdmin(rawUsername: String, password: String, roleRaw: String?): AuthResult<UserDto> {
        val username = rawUsername.trim()
        validateCredentials(username, password)?.let { return it }
        val existing = jdbcTemplate.queryForObject(
            "SELECT COUNT(*) FROM users WHERE LOWER(username) = LOWER(?)",
            Int::class.java,
            username
        ) ?: 0
        if (existing > 0) {
            return AuthResult.Failure("Username is already taken", 409)
        }
        val role = UserRole.fromString(roleRaw)
        val user = jdbcTemplate.queryForObject(
            """
            INSERT INTO users (username, password_hash, role, enabled)
            VALUES (?, ?, ?, TRUE)
            RETURNING id, username, role, enabled, created_at
            """.trimIndent(),
            { rs, _ ->
                UserDto(
                    id = rs.getLong("id"),
                    username = rs.getString("username"),
                    role = rs.getString("role"),
                    enabled = rs.getBoolean("enabled"),
                    createdAt = rs.getTimestamp("created_at").toInstant().toString()
                )
            },
            username,
            PasswordHasher.hash(password),
            role.name
        ) ?: return AuthResult.Failure("Failed to create user", 500)
        log.info("Admin created user (id={} username={} role={})", user.id, user.username, user.role)
        return AuthResult.Success(user)
    }

    fun updateUserByAdmin(
        userId: Long,
        roleRaw: String?,
        enabled: Boolean?,
        newPassword: String?
    ): AuthResult<UserDto> {
        if (!newPassword.isNullOrEmpty() && newPassword.length < 8) {
            return AuthResult.Failure("Password must be at least 8 characters", 400)
        }
        if (roleRaw != null) {
            jdbcTemplate.update("UPDATE users SET role = ? WHERE id = ?", UserRole.fromString(roleRaw).name, userId)
        }
        if (enabled != null) {
            jdbcTemplate.update("UPDATE users SET enabled = ? WHERE id = ?", enabled, userId)
            if (!enabled) {
                jdbcTemplate.update("DELETE FROM user_sessions WHERE user_id = ?", userId)
            }
        }
        if (!newPassword.isNullOrEmpty()) {
            jdbcTemplate.update("UPDATE users SET password_hash = ? WHERE id = ?", PasswordHasher.hash(newPassword), userId)
            jdbcTemplate.update("DELETE FROM user_sessions WHERE user_id = ?", userId)
        }
        val updated = jdbcTemplate.query(
            "SELECT id, username, role, enabled, created_at FROM users WHERE id = ?",
            { rs, _ ->
                UserDto(
                    id = rs.getLong("id"),
                    username = rs.getString("username"),
                    role = rs.getString("role"),
                    enabled = rs.getBoolean("enabled"),
                    createdAt = rs.getTimestamp("created_at").toInstant().toString()
                )
            },
            userId
        ).firstOrNull() ?: return AuthResult.Failure("User not found", 404)
        log.info("Admin updated user (id={} role={} enabled={})", updated.id, updated.role, updated.enabled)
        return AuthResult.Success(updated)
    }

    fun deleteUserByAdmin(userId: Long, actingAdminId: Long): AuthResult<Unit> {
        if (userId == actingAdminId) {
            return AuthResult.Failure("Cannot delete your own admin account", 400)
        }
        val deleted = jdbcTemplate.update("DELETE FROM users WHERE id = ?", userId)
        if (deleted == 0) {
            return AuthResult.Failure("User not found", 404)
        }
        log.info("Admin deleted user (id={} byAdminId={})", userId, actingAdminId)
        return AuthResult.Success(Unit)
    }

    private fun createSession(userId: Long): String {
        val token = PasswordHasher.generateOpaqueToken()
        val tokenHash = PasswordHasher.sha256Hex(token)
        val expiresAt = Timestamp.from(Instant.now().plus(sessionTtlDays, ChronoUnit.DAYS))
        jdbcTemplate.update(
            "INSERT INTO user_sessions (token_hash, user_id, expires_at) VALUES (?, ?, ?)",
            tokenHash,
            userId,
            expiresAt
        )
        jdbcTemplate.update(
            "UPDATE users SET last_login_at = NOW() WHERE id = ?",
            userId
        )
        return token
    }

    fun updatePreferredLanguage(userId: Long, rawLanguage: String): AuthResult<UserDto> {
        val lang = normalizeLanguage(rawLanguage)
        val user = jdbcTemplate.query(
            """
            UPDATE users
            SET preferred_language = ?
            WHERE id = ?
            RETURNING id, username, role, enabled, created_at, last_login_at, preferred_language
            """.trimIndent(),
            { rs, _ ->
                UserDto(
                    id = rs.getLong("id"),
                    username = rs.getString("username"),
                    role = rs.getString("role"),
                    enabled = rs.getBoolean("enabled"),
                    createdAt = rs.getTimestamp("created_at").toInstant().toString(),
                    lastLoginAt = rs.getTimestamp("last_login_at")?.toInstant()?.toString(),
                    preferredLanguage = normalizeLanguage(rs.getString("preferred_language"))
                )
            },
            lang,
            userId
        ).firstOrNull() ?: return AuthResult.Failure("User not found", 404)
        return AuthResult.Success(user)
    }

    private fun normalizeLanguage(raw: String?): String =
        SupportedLanguage.normalize(raw)

    private fun validateCredentials(username: String, password: String): AuthResult.Failure? {
        if (!usernameRegex.matches(username)) {
            return AuthResult.Failure("Username must be 3-32 characters (letters, digits, . _ -)", 400)
        }
        if (password.length < 8) {
            return AuthResult.Failure("Password must be at least 8 characters", 400)
        }
        return null
    }
}

package com.streetstracker.auth

import jakarta.servlet.http.HttpServletRequest
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PatchMapping
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController

data class CredentialsRequest(val username: String = "", val password: String = "")
data class UpdatePreferencesRequest(val preferredLanguage: String? = null)
data class AdminCreateUserRequest(val username: String = "", val password: String = "", val role: String? = "USER")
data class AdminUpdateUserRequest(val role: String? = null, val enabled: Boolean? = null, val password: String? = null)

object AuthRequestHelper {
    const val ATTR_USER = "authUser"

    fun extractToken(request: HttpServletRequest): String? {
        val header = request.getHeader("Authorization")
        if (!header.isNullOrBlank() && header.startsWith("Bearer ", ignoreCase = true)) {
            return header.substring(7).trim().ifEmpty { null }
        }
        return request.getParameter("token")?.trim()?.ifEmpty { null }
    }

    fun currentUser(request: HttpServletRequest): UserDto? =
        request.getAttribute(ATTR_USER) as? UserDto
}

@RestController
@RequestMapping("/api/v1/auth")
class AuthController(
    private val authService: AuthService
) {
    @PostMapping("/register")
    fun register(@RequestBody req: CredentialsRequest): ResponseEntity<Any> =
        when (val res = authService.register(req.username, req.password)) {
            is AuthResult.Success -> ResponseEntity.ok(res.value)
            is AuthResult.Failure -> ResponseEntity.status(res.statusCode).body(mapOf("error" to res.message))
        }

    @PostMapping("/login")
    fun login(@RequestBody req: CredentialsRequest): ResponseEntity<Any> =
        when (val res = authService.login(req.username, req.password)) {
            is AuthResult.Success -> ResponseEntity.ok(res.value)
            is AuthResult.Failure -> ResponseEntity.status(res.statusCode).body(mapOf("error" to res.message))
        }

    @PostMapping("/logout")
    fun logout(request: HttpServletRequest): ResponseEntity<Map<String, String>> {
        AuthRequestHelper.extractToken(request)?.let(authService::logout)
        return ResponseEntity.ok(mapOf("status" to "logged_out"))
    }

    @GetMapping("/me")
    fun me(request: HttpServletRequest): ResponseEntity<Any> {
        val token = AuthRequestHelper.extractToken(request)
            ?: return ResponseEntity.status(401).body(mapOf("error" to "Authentication required"))
        val user = authService.findUserByToken(token)
            ?: return ResponseEntity.status(401).body(mapOf("error" to "Invalid or expired session"))
        return ResponseEntity.ok(user)
    }

    @PatchMapping("/preferences")
    fun updatePreferences(
        @RequestBody req: UpdatePreferencesRequest,
        request: HttpServletRequest
    ): ResponseEntity<Any> {
        val user = AuthRequestHelper.currentUser(request)
            ?: return ResponseEntity.status(401).body(mapOf("error" to "Authentication required"))
        val supported = SupportedLanguage.fromCodeOrNull(req.preferredLanguage ?: "en")
            ?: return ResponseEntity.badRequest().body(mapOf("error" to "Unsupported language: ${req.preferredLanguage}"))
        return when (val res = authService.updatePreferredLanguage(user.id, supported.code)) {
            is AuthResult.Success -> ResponseEntity.ok(res.value)
            is AuthResult.Failure -> ResponseEntity.status(res.statusCode).body(mapOf("error" to res.message))
        }
    }
}

@RestController
@RequestMapping("/api/v1/admin/users")
class AdminUsersController(
    private val authService: AuthService
) {
    @GetMapping
    fun listUsers(request: HttpServletRequest): ResponseEntity<Any> {
        requireAdmin(request) ?: return ResponseEntity.status(403).body(mapOf("error" to "Admin access required"))
        return ResponseEntity.ok(authService.listUsers())
    }

    @PostMapping
    fun createUser(@RequestBody req: AdminCreateUserRequest, request: HttpServletRequest): ResponseEntity<Any> {
        requireAdmin(request) ?: return ResponseEntity.status(403).body(mapOf("error" to "Admin access required"))
        return when (val res = authService.createUserByAdmin(req.username, req.password, req.role)) {
            is AuthResult.Success -> ResponseEntity.ok(res.value)
            is AuthResult.Failure -> ResponseEntity.status(res.statusCode).body(mapOf("error" to res.message))
        }
    }

    @PatchMapping("/{id}")
    fun updateUser(
        @PathVariable id: Long,
        @RequestBody req: AdminUpdateUserRequest,
        request: HttpServletRequest
    ): ResponseEntity<Any> {
        requireAdmin(request) ?: return ResponseEntity.status(403).body(mapOf("error" to "Admin access required"))
        return when (val res = authService.updateUserByAdmin(id, req.role, req.enabled, req.password)) {
            is AuthResult.Success -> ResponseEntity.ok(res.value)
            is AuthResult.Failure -> ResponseEntity.status(res.statusCode).body(mapOf("error" to res.message))
        }
    }

    @DeleteMapping("/{id}")
    fun deleteUser(@PathVariable id: Long, request: HttpServletRequest): ResponseEntity<Any> {
        val admin = requireAdmin(request)
            ?: return ResponseEntity.status(403).body(mapOf("error" to "Admin access required"))
        return when (val res = authService.deleteUserByAdmin(id, admin.id)) {
            is AuthResult.Success -> ResponseEntity.ok(mapOf("status" to "deleted"))
            is AuthResult.Failure -> ResponseEntity.status(res.statusCode).body(mapOf("error" to res.message))
        }
    }

    private fun requireAdmin(request: HttpServletRequest): UserDto? {
        val user = AuthRequestHelper.currentUser(request)
            ?: AuthRequestHelper.extractToken(request)?.let(authService::findUserByToken)
            ?: return null
        return user.takeIf { it.id == 1L || it.role.equals("ADMIN", ignoreCase = true) }
    }
}

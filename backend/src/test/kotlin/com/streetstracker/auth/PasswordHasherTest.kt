package com.streetstracker.auth

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class PasswordHasherTest {

    @Test
    fun `hash and verify succeed for matching password and fail for wrong password`() {
        val hash = PasswordHasher.hash("correct-horse-battery", iterations = 1_000)
        assertTrue(hash.startsWith("pbkdf2_sha256$1000$"))
        assertTrue(PasswordHasher.verify("correct-horse-battery", hash))
        assertFalse(PasswordHasher.verify("wrong-password", hash))
    }

    @Test
    fun `hash produces unique random salt each time`() {
        val h1 = PasswordHasher.hash("same-password", iterations = 1_000)
        val h2 = PasswordHasher.hash("same-password", iterations = 1_000)
        assertNotEquals(h1, h2)
    }

    @Test
    fun `verify rejects malformed hashes`() {
        assertFalse(PasswordHasher.verify("password", "not-a-valid-hash"))
        assertFalse(PasswordHasher.verify("password", "pbkdf2_sha256\$0\$abc\$def"))
        assertFalse(PasswordHasher.verify("password", "bcrypt\$10\$abc\$def"))
    }

    @Test
    fun `sha256Hex returns 64-char lowercase hex digest`() {
        val digest = PasswordHasher.sha256Hex("hello")
        assertEquals(64, digest.length)
        assertEquals("2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", digest)
    }

    @Test
    fun `generateOpaqueToken produces unique url-safe tokens`() {
        val t1 = PasswordHasher.generateOpaqueToken()
        val t2 = PasswordHasher.generateOpaqueToken()
        assertNotEquals(t1, t2)
        assertTrue(t1.length >= 40)
    }
}

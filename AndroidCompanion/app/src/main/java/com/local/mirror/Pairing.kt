package com.local.mirror

import android.content.Context
import java.security.SecureRandom

/** 6-digit pairing code -> long random token stored on the phone. */
object Pairing {
    private val rnd = SecureRandom()
    @Volatile var code: String = newCode()
    private var fails = 0

    /** Pick a fresh code. Macs that are already paired stay paired. */
    @Synchronized fun refresh() { code = newCode(); fails = 0 }

    private fun newCode() = (100000 + SecureRandom().nextInt(900000)).toString()

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("pairing", Context.MODE_PRIVATE)

    @Synchronized
    fun tryPair(ctx: Context, given: String): String? {
        if (given == code) {
            val bytes = ByteArray(24).also { rnd.nextBytes(it) }
            val token = bytes.joinToString("") { "%02x".format(it) }
            val set = prefs(ctx).getStringSet("tokens", emptySet())!!.toMutableSet()
            set.add(token)
            prefs(ctx).edit().putStringSet("tokens", set).apply()
            code = newCode()
            fails = 0
            return token
        }
        fails++
        if (fails >= 5) { code = newCode(); fails = 0 }
        return null
    }

    fun valid(ctx: Context, token: String?): Boolean =
        token != null && prefs(ctx).getStringSet("tokens", emptySet())!!.contains(token)

    fun forgetAll(ctx: Context) = prefs(ctx).edit().remove("tokens").apply()
}

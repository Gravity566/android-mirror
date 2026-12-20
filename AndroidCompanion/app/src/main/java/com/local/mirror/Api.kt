package com.local.mirror

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.CallLog
import android.provider.ContactsContract
import android.provider.Telephony
import android.telecom.TelecomManager
import android.telephony.SmsManager
import android.telephony.TelephonyManager
import org.json.JSONArray
import org.json.JSONObject

/** Wakes long-poll requests the moment something changes, so nothing has to poll. */
object Signal {
    val lock = Object()
    fun poke() = synchronized(lock) { lock.notifyAll() }
}

class Api(private val ctx: Context) {
    companion object {
        @Volatile var smsVersion = 0
        @Volatile var incoming = ""
        private val sentFromMac = ArrayList<JSONObject>()
    }

    private var nameCache: Map<String, String> = emptyMap()
    private var nameCacheTime = 0L

    private fun ok(o: Any) = Response(200, o.toString())
    private fun err(code: Int, msg: String) = Response(code, JSONObject().put("error", msg).toString())
    private fun has(p: String) = ctx.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED
    private fun tail(n: String): String = n.filter { it.isDigit() }.takeLast(9)
    private fun isNumber(a: String) = a.none { it.isLetter() }

    fun handle(r: Request): Response {
        if (r.path == "/pair" && r.method == "POST") {
            val body = JSONObject(r.body.ifEmpty { "{}" })
            val token = Pairing.tryPair(ctx, body.optString("code"))
                ?: return err(403, t("Wrong code"))
            return ok(JSONObject().put("token", token).put("device", Build.MODEL))
        }
        val token = r.headers["authorization"]?.removePrefix("Bearer ")?.trim()
        if (!Pairing.valid(ctx, token)) return err(401, t("Not paired"))
        return when (r.path) {
            "/state" -> state(r.query)
            "/conversations" -> conversations()
            "/thread" -> thread(r.query["address"] ?: "")
            "/sms/send" -> sendSms(JSONObject(r.body))
            "/contacts" -> contacts()
            "/calls" -> calls()
            "/call/dial" -> dial(JSONObject(r.body).optString("number"))
            "/call/answer" -> telecom { it.acceptRingingCall() }
            "/call/end" -> telecom { @Suppress("DEPRECATION") it.endCall() }
            "/notifications" -> notifications()
            "/mac/link" -> {
                val b = JSONObject(r.body)
                val host = b.optString("host")
                if (!Regex("^[0-9]{1,3}(\\.[0-9]{1,3}){3}$").matches(host)) return err(400, t("Bad address"))
                ctx.getSharedPreferences("mac", Context.MODE_PRIVATE).edit()
                    .putString("host", host).putInt("port", b.optInt("port", 8766))
                    .putString("token", b.optString("token")).putString("name", b.optString("name", "Mac"))
                    .apply()
                ok(JSONObject().put("ok", true))
            }
            "/mac/unlink" -> {
                ctx.getSharedPreferences("mac", Context.MODE_PRIVATE).edit().clear().apply()
                ok(JSONObject().put("ok", true))
            }
            "/notifications/dismiss" -> {
                NotifStore.service?.cancelNotification(JSONObject(r.body).optString("key")); ok(JSONObject().put("ok", true))
            }
            else -> err(404, t("Not found"))
        }
    }

    private fun callName(): String {
        if (!has(Manifest.permission.READ_PHONE_STATE)) return "idle"
        val tm = ctx.getSystemService(TelephonyManager::class.java)
        @Suppress("DEPRECATION")
        return when (tm.callState) {
            TelephonyManager.CALL_STATE_RINGING -> "ringing"
            TelephonyManager.CALL_STATE_OFFHOOK -> "offhook"
            else -> "idle"
        }
    }

    private fun stateHash(): String = "${callName()}|$incoming|$smsVersion|${NotifStore.version}"

    /** With wait=1&h=<last hash> this holds the request open (no CPU, no radio) until something changes. */
    private fun state(q: Map<String, String>): Response {
        if (q["wait"] == "1") {
            val last = q["h"] ?: ""
            val end = System.currentTimeMillis() + 25_000
            synchronized(Signal.lock) {
                while (stateHash() == last && System.currentTimeMillis() < end) {
                    Signal.lock.wait(5_000)
                }
            }
        }
        val call = callName()
        val missing = JSONArray()
        listOf(
            Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.READ_CONTACTS,
            Manifest.permission.READ_CALL_LOG, Manifest.permission.CALL_PHONE,
            Manifest.permission.ANSWER_PHONE_CALLS, Manifest.permission.READ_PHONE_STATE
        ).filter { !has(it) }.forEach { missing.put(it.substringAfterLast('.')) }
        return ok(
            JSONObject().put("device", Build.MODEL).put("call", call)
                .put("incoming", if (call == "ringing") incoming else "")
                .put("smsVersion", smsVersion).put("notifVersion", NotifStore.version)
                .put("notificationAccess", NotifStore.service != null)
                .put("missingPermissions", missing).put("hash", stateHash())
        )
    }

    private fun names(): Map<String, String> {
        if (System.currentTimeMillis() - nameCacheTime < 60_000) return nameCache
        val m = HashMap<String, String>()
        if (has(Manifest.permission.READ_CONTACTS)) {
            ctx.contentResolver.query(
                ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                arrayOf(ContactsContract.CommonDataKinds.Phone.NUMBER, ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME),
                null, null, null
            )?.use { c -> while (c.moveToNext()) m[tail(c.getString(0) ?: "")] = c.getString(1) ?: "" }
        }
        nameCache = m
        nameCacheTime = System.currentTimeMillis()
        return m
    }

    private fun nameFor(address: String) = if (isNumber(address)) names()[tail(address)] ?: "" else address

    private fun conversations(): Response {
        if (!has(Manifest.permission.READ_SMS)) return err(403, t("%s not granted").format("READ_SMS"))
        val seen = LinkedHashMap<String, JSONObject>()
        ctx.contentResolver.query(
            Telephony.Sms.CONTENT_URI, arrayOf("address", "date", "type", "body"),
            null, null, "date DESC LIMIT 1500"
        )?.use { c ->
            while (c.moveToNext()) {
                val addr = c.getString(0) ?: continue
                val key = if (isNumber(addr)) tail(addr) else addr
                if (seen.containsKey(key)) continue
                seen[key] = JSONObject().put("address", addr).put("name", nameFor(addr))
                    .put("date", c.getLong(1)).put("outgoing", c.getInt(2) != 1)
                    .put("body", c.getString(3) ?: "")
            }
        }
        synchronized(sentFromMac) {
            for (s in sentFromMac) {
                val addr = s.getString("address")
                val key = if (isNumber(addr)) tail(addr) else addr
                val cur = seen[key]
                if (cur == null || cur.getLong("date") < s.getLong("date")) {
                    seen[key] = JSONObject().put("address", addr).put("name", nameFor(addr))
                        .put("date", s.getLong("date")).put("outgoing", true).put("body", s.getString("body"))
                }
            }
        }
        val arr = JSONArray()
        seen.values.sortedByDescending { it.getLong("date") }.forEach { arr.put(it) }
        return ok(arr)
    }

    private fun thread(address: String): Response {
        if (!has(Manifest.permission.READ_SMS)) return err(403, t("%s not granted").format("READ_SMS"))
        val sel = if (isNumber(address)) "address LIKE ?" else "address = ?"
        val arg = if (isNumber(address)) "%" + tail(address) else address
        val rows = ArrayList<JSONObject>()
        ctx.contentResolver.query(
            Telephony.Sms.CONTENT_URI, arrayOf("date", "type", "body"),
            sel, arrayOf(arg), "date DESC LIMIT 300"
        )?.use { c ->
            while (c.moveToNext()) {
                rows.add(JSONObject().put("date", c.getLong(0)).put("outgoing", c.getInt(1) != 1).put("body", c.getString(2) ?: ""))
            }
        }
        synchronized(sentFromMac) {
            for (s in sentFromMac) {
                if (tail(s.getString("address")) != tail(address) && s.getString("address") != address) continue
                val dup = rows.any { it.getBoolean("outgoing") && it.getString("body") == s.getString("body") &&
                    Math.abs(it.getLong("date") - s.getLong("date")) < 120_000 }
                if (!dup) rows.add(JSONObject().put("date", s.getLong("date")).put("outgoing", true).put("body", s.getString("body")))
            }
        }
        rows.sortBy { it.getLong("date") }
        val arr = JSONArray()
        rows.forEach { arr.put(it) }
        return ok(arr)
    }

    private fun sendSms(b: JSONObject): Response {
        if (!has(Manifest.permission.SEND_SMS)) return err(403, t("%s not granted").format("SEND_SMS"))
        val to = b.optString("to").trim()
        val text = b.optString("text")
        if (to.isEmpty() || text.isEmpty()) return err(400, t("Missing number or text"))
        val sms = ctx.getSystemService(SmsManager::class.java)
        val parts = sms.divideMessage(text)
        if (parts.size > 1) sms.sendMultipartTextMessage(to, null, parts, null, null)
        else sms.sendTextMessage(to, null, text, null, null)
        synchronized(sentFromMac) {
            sentFromMac.add(JSONObject().put("address", to).put("date", System.currentTimeMillis()).put("body", text))
            if (sentFromMac.size > 200) sentFromMac.removeAt(0)
        }
        smsVersion++
        Signal.poke()
        return ok(JSONObject().put("sent", true))
    }

    private fun contacts(): Response {
        if (!has(Manifest.permission.READ_CONTACTS)) return err(403, t("%s not granted").format("READ_CONTACTS"))
        val seen = HashSet<String>()
        val arr = JSONArray()
        ctx.contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            arrayOf(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER),
            null, null, ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " COLLATE NOCASE ASC"
        )?.use { c ->
            while (c.moveToNext()) {
                val name = c.getString(0) ?: continue
                val num = c.getString(1) ?: continue
                if (seen.add(name + tail(num))) arr.put(JSONObject().put("name", name).put("number", num))
            }
        }
        return ok(arr)
    }

    private fun calls(): Response {
        if (!has(Manifest.permission.READ_CALL_LOG)) return err(403, t("%s not granted").format("READ_CALL_LOG"))
        val arr = JSONArray()
        val args = android.os.Bundle().apply {
            putString(android.content.ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "date DESC")
            putInt(android.content.ContentResolver.QUERY_ARG_LIMIT, 100)
        }
        ctx.contentResolver.query(
            CallLog.Calls.CONTENT_URI,
            arrayOf(CallLog.Calls.NUMBER, CallLog.Calls.DATE, CallLog.Calls.DURATION, CallLog.Calls.TYPE, CallLog.Calls.CACHED_NAME),
            args, null
        )?.use { c ->
            while (c.moveToNext()) {
                val num = c.getString(0) ?: ""
                val cached = c.getString(4) ?: ""
                arr.put(JSONObject().put("number", num).put("date", c.getLong(1)).put("duration", c.getInt(2))
                    .put("type", c.getInt(3)).put("name", cached.ifEmpty { nameFor(num) }))
            }
        }
        return ok(arr)
    }

    private fun dial(number: String): Response {
        if (!has(Manifest.permission.CALL_PHONE)) return err(403, t("%s not granted").format("CALL_PHONE"))
        if (number.isBlank()) return err(400, t("Missing number"))
        ctx.getSystemService(TelecomManager::class.java).placeCall(Uri.fromParts("tel", number.trim(), null), null)
        return ok(JSONObject().put("calling", number))
    }

    private fun telecom(action: (TelecomManager) -> Unit): Response {
        if (!has(Manifest.permission.ANSWER_PHONE_CALLS)) return err(403, t("%s not granted").format("ANSWER_PHONE_CALLS"))
        action(ctx.getSystemService(TelecomManager::class.java))
        return ok(JSONObject().put("ok", true))
    }

    private fun notifications(): Response {
        val arr = JSONArray()
        synchronized(NotifStore.items) {
            NotifStore.items.values.sortedByDescending { it.time }.forEach {
                arr.put(JSONObject().put("key", it.key).put("package", it.pkg).put("app", it.app)
                    .put("title", it.title).put("text", it.text).put("time", it.time))
            }
        }
        return ok(arr)
    }
}

package com.local.mirror

import android.content.Context

/** "en" or "uz". Saved between launches. */
object Lang {
    @Volatile var code = "uz"

    fun load(ctx: Context) {
        code = ctx.getSharedPreferences("lang", Context.MODE_PRIVATE).getString("code", "uz") ?: "uz"
    }

    fun set(ctx: Context, c: String) {
        ctx.getSharedPreferences("lang", Context.MODE_PRIVATE).edit().putString("code", c).apply()
        code = c
    }

    val uz: Map<String, String> = mapOf(
        "Use your phone from your Mac" to "Telefoningizni Mac orqali boshqaring",
        "Type this code on your Mac" to "Bu kodni Mac'da kiriting",
        "Start connection" to "Ulanishni boshlash",
        "Turn off connection" to "Ulanishni oʻchirish",
        "Turn off the connection?" to "Ulanishni oʻchirasizmi?",
        "Your Mac won't be able to reach this phone until you start it again." to "Qayta yoqmaguningizcha Mac bu telefonga ulana olmaydi.",
        "Turn off" to "Oʻchirish",
        "Keep on" to "Yoqiq qoldirish",
        "Your Mac" to "Mac'ingiz",
        "Open Mac screen" to "Mac ekranini ochish",
        "Set up (once)" to "Sozlash (bir marta)",
        "Messages, calls, contacts" to "Xabarlar, qoʻngʻiroqlar, kontaktlar",
        "Allow" to "Ruxsat berish",
        "Notifications" to "Bildirishnomalar",
        "Keep running" to "Doim ishlab turishi",
        "If notifications say \"Restricted setting\": Settings > Apps > Android Mirror > ⋮ > Allow restricted settings." to "Agar bildirishnomada «Restricted setting» (cheklangan sozlama) deb chiqsa: Sozlamalar > Ilovalar > Android Mirror > ⋮ > «Allow restricted settings» (cheklangan sozlamalarga ruxsat berish).",
        "Private by design" to "Maxfiylik asosida yaratilgan",
        "Everything stays on your Wi-Fi. Only Macs you pair with the code can connect." to "Hammasi sizning Wi-Fi tarmogʻingizda qoladi. Faqat kod bilan ulagan Mac'lar ulana oladi.",
        "Forget all paired Macs" to "Ulangan barcha Mac'larni unutish",
        "Allowed" to "Ruxsat berilgan",
        "Needed to read and send texts and calls" to "Xabar va qoʻngʻiroqlarni oʻqish hamda yuborish uchun kerak",
        "Shows phone notifications on your Mac" to "Telefon bildirishnomalarini Mac'da koʻrsatadi",
        "Stops Android from turning this off" to "Android bu ilovani oʻchirib qoʻyishining oldini oladi",
        "is ready to show its screen." to "ekranini koʻrsatishga tayyor.",
        "On your Mac open Android Mirror, go to \"Mac on phone\" and switch it on." to "Mac'da Android Mirror ni oching, «Mac telefonda» boʻlimiga oʻting va uni yoqing.",
        "Ready for your Mac" to "Mac uchun tayyor",
        "Not connected" to "Ulanmagan",
        "Phone address:" to "Telefon manzili:",
        "Keyboard" to "Klaviatura",
        "Direct" to "Toʻgʻridan-toʻgʻri",
        "Pan off" to "Siljitish: oʻchiq",
        "Pan on" to "Siljitish: yoqiq",
        "Fit" to "Moslash",
        "⌘ off" to "⌘ oʻchiq",
        "⌘ on" to "⌘ yoqiq",
        "Copy" to "Nusxa",
        "Paste" to "Qoʻyish",
        "Switch app" to "Ilovani almashtirish",
        "Close" to "Yopish",
        "Your Mac is view only, or Accessibility isn't allowed on it." to "Mac faqat koʻrish rejimida yoki unda Accessibility ruxsati berilmagan.",
        "Your Mac stopped sharing." to "Mac ulashishni toʻxtatdi.",
        "Can't reach your Mac. Is it on the same Wi-Fi?" to "Mac'ga ulanib boʻlmadi. U bir xil Wi-Fi tarmogʻidami?",
        "Connecting to your Mac…" to "Mac'ga ulanmoqda…",
        "Connection" to "Ulanish",
        "Android Mirror is running" to "Android Mirror ishlamoqda",
        "Your Mac can connect on this Wi-Fi network" to "Mac'ingiz shu Wi-Fi tarmogʻida ulana oladi",
        "Wrong code" to "Kod notoʻgʻri",
        "Not paired" to "Ulanmagan",
        "Not found" to "Topilmadi",
        "Missing number or text" to "Raqam yoki matn yoʻq",
        "Missing number" to "Raqam yoʻq",
        "Bad address" to "Notoʻgʻri manzil",
        "%s not granted" to "%s ruxsati berilmagan",
    )
}

fun t(s: String): String = if (Lang.code == "uz") Lang.uz[s] ?: s else s

package com.local.mirror

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : Activity() {
    private val blue = Color.parseColor("#2563EB")
    private val green = Color.parseColor("#16A34A")
    private val ink = Color.parseColor("#111827")
    private val muted = Color.parseColor("#6B7280")
    private val page = Color.parseColor("#F3F5F9")
    private val handler = Handler(Looper.getMainLooper())

    private val perms = arrayOf(
        Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.READ_CONTACTS,
        Manifest.permission.READ_CALL_LOG, Manifest.permission.CALL_PHONE,
        Manifest.permission.ANSWER_PHONE_CALLS, Manifest.permission.READ_PHONE_STATE,
        Manifest.permission.POST_NOTIFICATIONS
    )

    private class Step(val badge: TextView, val sub: TextView, val button: Button)
    private lateinit var permStep: Step
    private lateinit var notifStep: Step
    private lateinit var batteryStep: Step
    private lateinit var statusDot: View
    private lateinit var statusText: TextView
    private lateinit var codeLabel: TextView
    private lateinit var code: TextView
    private lateinit var address: TextView
    private lateinit var mainButton: Button
    private lateinit var macStatus: TextView
    private lateinit var macButton: Button
    private lateinit var stopLink: TextView

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private fun rounded(color: Int, radiusDp: Int) = GradientDrawable().apply {
        setColor(color); cornerRadius = dp(radiusDp).toFloat()
    }

    private fun label(s: String, size: Float, color: Int = ink, bold: Boolean = false) = TextView(this).apply {
        text = s; textSize = size; setTextColor(color)
        if (bold) setTypeface(null, Typeface.BOLD)
    }

    private fun pill(s: String, color: Int, onClick: () -> Unit) = Button(this).apply {
        text = s; isAllCaps = false; textSize = 15f; setTextColor(Color.WHITE)
        background = rounded(color, 14); stateListAnimator = null
        setPadding(dp(18), dp(10), dp(18), dp(10))
        setOnClickListener { onClick() }
    }

    private fun card(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = rounded(Color.WHITE, 20)
        setPadding(dp(18), dp(16), dp(18), dp(16))
        elevation = dp(2).toFloat()
        layoutParams = LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(14) }
    }

    private fun step(parent: LinearLayout, n: Int, title: String, buttonText: String, onClick: () -> Unit): Step {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(8), 0, dp(8))
        }
        val badge = label("$n", 15f, Color.WHITE, true).apply {
            gravity = Gravity.CENTER; background = rounded(blue, 18)
            layoutParams = LinearLayout.LayoutParams(dp(34), dp(34)).apply { rightMargin = dp(14) }
        }
        val texts = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, -2, 1f)
        }
        val sub = label("", 13f, muted)
        texts.addView(label(title, 16f, ink, true)); texts.addView(sub)
        val btn = pill(buttonText, blue, onClick).apply { textSize = 13f; setPadding(dp(14), dp(6), dp(14), dp(6)) }
        row.addView(badge); row.addView(texts); row.addView(btn)
        parent.addView(row)
        return Step(badge, sub, btn)
    }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Lang.load(this)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setBackgroundColor(page)
            setPadding(dp(20), dp(44), dp(20), dp(28))
        }

        // Header with logo
        val header = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val logo = ImageView(this).apply {
            setImageResource(R.drawable.ic_launcher_foreground)
            background = GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(blue, Color.parseColor("#06B6D4")))
                .apply { cornerRadius = dp(16).toFloat() }
            layoutParams = LinearLayout.LayoutParams(dp(56), dp(56)).apply { rightMargin = dp(14) }
        }
        val titles = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        titles.addView(label("Android Mirror", 24f, ink, true))
        titles.addView(label(t("Use your phone from your Mac"), 14f, muted))
        header.addView(logo); header.addView(titles)
        header.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        fun langButton(code: String, name: String) = TextView(this).apply {
            text = name; textSize = 13f; gravity = Gravity.CENTER
            val on = Lang.code == code
            setTextColor(if (on) Color.WHITE else blue)
            background = rounded(if (on) blue else Color.parseColor("#E5E7EB"), 10)
            setPadding(dp(10), dp(6), dp(10), dp(6))
            layoutParams = LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(4) }
            setOnClickListener { if (Lang.code != code) { Lang.set(this@MainActivity, code); recreate() } }
        }
        header.addView(langButton("en", "EN"))
        header.addView(langButton("uz", "UZ"))
        root.addView(header)

        // Status card
        val status = card()
        val statusRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        statusDot = View(this).apply { layoutParams = LinearLayout.LayoutParams(dp(12), dp(12)).apply { rightMargin = dp(10) } }
        statusText = label("", 17f, ink, true)
        statusRow.addView(statusDot); statusRow.addView(statusText)
        codeLabel = label(t("Type this code on your Mac"), 14f, muted).apply { gravity = Gravity.CENTER; setPadding(0, dp(14), 0, 0) }
        code = label("", 44f, blue, true).apply { gravity = Gravity.CENTER; letterSpacing = 0.15f; typeface = Typeface.MONOSPACE }
        address = label("", 13f, muted).apply { gravity = Gravity.CENTER }
        mainButton = pill(t("Start connection"), blue) {
            startForegroundService(Intent(this, CompanionService::class.java))
            handler.postDelayed({ refresh() }, 400)
        }.apply { textSize = 17f; layoutParams = LinearLayout.LayoutParams(-1, dp(52)).apply { topMargin = dp(14) } }
        stopLink = label(t("Turn off connection"), 13f, muted).apply {
            gravity = Gravity.CENTER; setPadding(0, dp(18), 0, dp(4)); paintFlags = paintFlags or android.graphics.Paint.UNDERLINE_TEXT_FLAG
            setOnClickListener {
                android.app.AlertDialog.Builder(this@MainActivity)
                    .setTitle(t("Turn off the connection?"))
                    .setMessage(t("Your Mac won't be able to reach this phone until you start it again."))
                    .setPositiveButton(t("Turn off")) { _, _ -> stopService(Intent(this@MainActivity, CompanionService::class.java)); handler.postDelayed({ refresh() }, 400) }
                    .setNegativeButton(t("Keep on"), null).show()
            }
        }
        status.addView(statusRow); status.addView(codeLabel); status.addView(code); status.addView(address)
        status.addView(mainButton); status.addView(stopLink)
        root.addView(status)

        val macCard = card()
        macCard.addView(label(t("Your Mac"), 13f, muted, true))
        macStatus = label("", 15f, ink).apply { setPadding(0, dp(6), 0, dp(6)) }
        macCard.addView(macStatus)
        macButton = pill(t("Open Mac screen"), blue) {
            startActivity(Intent(this, MacViewActivity::class.java))
        }
        macCard.addView(macButton)
        root.addView(macCard)

        // Setup steps
        val setup = card()
        setup.addView(label(t("Set up (once)"), 13f, muted, true))
        permStep = step(setup, 1, t("Messages, calls, contacts"), t("Allow")) { requestPermissions(perms, 1) }
        notifStep = step(setup, 2, t("Notifications"), t("Allow")) {
            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
        }
        batteryStep = step(setup, 3, t("Keep running"), t("Allow")) {
            try {
                startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            } catch (_: Exception) {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            }
        }
        setup.addView(label(
            t("If notifications say \"Restricted setting\": Settings > Apps > Android Mirror > ⋮ > Allow restricted settings."),
            12f, muted
        ).apply { setPadding(0, dp(8), 0, 0) })
        root.addView(setup)

        // Privacy
        val priv = card()
        priv.addView(label(t("Private by design"), 14f, ink, true))
        priv.addView(label(t("Everything stays on your Wi-Fi. Only Macs you pair with the code can connect."), 13f, muted))
        priv.addView(pill(t("Forget all paired Macs"), Color.parseColor("#DC2626")) {
            Pairing.forgetAll(this); refresh()
        }.apply { textSize = 13f; layoutParams = LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(10) } })
        root.addView(priv)

        setContentView(ScrollView(this).apply { setBackgroundColor(page); addView(root) })
    }

    override fun onResume() { super.onResume(); Pairing.refresh(); tick() }
    override fun onPause() { super.onPause(); handler.removeCallbacksAndMessages(null) }
    private fun tick() { refresh(); handler.postDelayed({ tick() }, 2000) }

    private fun mark(s: Step, done: Boolean, doneText: String, todoText: String) {
        s.badge.text = if (done) "✓" else s.badge.text
        s.badge.background = rounded(if (done) green else blue, 18)
        s.sub.text = if (done) doneText else todoText
        s.button.visibility = if (done) View.GONE else View.VISIBLE
    }

    private fun refresh() {
        val permsOk = perms.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
        val notifOk = Settings.Secure.getString(contentResolver, "enabled_notification_listeners")
            ?.contains(packageName) == true
        val batteryOk = getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)
        mark(permStep, permsOk, t("Allowed"), t("Needed to read and send texts and calls"))
        mark(notifStep, notifOk, t("Allowed"), t("Shows phone notifications on your Mac"))
        mark(batteryStep, batteryOk, t("Allowed"), t("Stops Android from turning this off"))

        val mac = getSharedPreferences("mac", MODE_PRIVATE)
        val macReady = !mac.getString("token", "").isNullOrEmpty()
        macStatus.text = if (macReady) "${mac.getString("name", "Mac")} " + t("is ready to show its screen.")
            else t("On your Mac open Android Mirror, go to \"Mac on phone\" and switch it on.")
        macButton.visibility = if (macReady) View.VISIBLE else View.GONE

        val running = CompanionService.running
        statusDot.background = rounded(if (running) green else Color.parseColor("#9CA3AF"), 6)
        statusText.text = if (running) t("Ready for your Mac") else t("Not connected")
        codeLabel.visibility = if (running) View.VISIBLE else View.GONE
        code.visibility = if (running) View.VISIBLE else View.GONE
        address.visibility = if (running) View.VISIBLE else View.GONE
        if (running) {
            code.text = Pairing.code
            address.text = t("Phone address:") + " ${ip()}:${CompanionService.port}"
        }
        mainButton.visibility = if (running) View.GONE else View.VISIBLE
        stopLink.visibility = if (running) View.VISIBLE else View.GONE
    }

    private fun ip(): String = try {
        NetworkInterface.getNetworkInterfaces().toList().flatMap { it.inetAddresses.toList() }
            .firstOrNull { it is Inet4Address && !it.isLoopbackAddress && it.isSiteLocalAddress }?.hostAddress ?: "unknown"
    } catch (_: Exception) { "unknown" }
}

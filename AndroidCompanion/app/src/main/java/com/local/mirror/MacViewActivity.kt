package com.local.mirror

import android.app.Activity
import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/** Shows your Mac's screen and sends touches and typing back to it. */
class MacViewActivity : Activity() {
    private lateinit var macView: MacView
    private lateinit var typeBox: EditText
    private lateinit var bar: HorizontalScrollView
    private lateinit var cmdButton: Button
    private lateinit var modeButton: Button
    private lateinit var panButton: Button
    private lateinit var barToggle: TextView
    private var host = ""
    private var port = 8766
    private var token = ""
    @Volatile private var running = true
    private val io = Executors.newSingleThreadExecutor()
    private val queued = AtomicInteger(0)
    private var cmd = false
    private var clearing = false

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Lang.load(this)
        val p = getSharedPreferences("mac", Context.MODE_PRIVATE)
        host = p.getString("host", "") ?: ""
        token = p.getString("token", "") ?: ""
        port = p.getInt("port", 8766)
        if (host.isEmpty() || token.isEmpty()) { finish(); return }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR

        macView = MacView(this) { send(it) }
        typeBox = EditText(this).apply {
            alpha = 0.01f
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
            imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_ACTION_NONE
            setOnKeyListener { _, code, ev ->
                if (ev.action == KeyEvent.ACTION_DOWN) {
                    when (code) {
                        KeyEvent.KEYCODE_DEL -> { key("delete"); true }
                        KeyEvent.KEYCODE_ENTER -> { key("return"); true }
                        else -> false
                    }
                } else false
            }
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, a: Int, c: Int, d: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                    if (clearing) return
                    if (count > 0 && s != null) typed(s.subSequence(start, start + count).toString())
                    else if (before > count) repeat(before - count) { key("delete") }
                }
                override fun afterTextChanged(e: Editable?) {
                    if (e != null && e.isNotEmpty()) { clearing = true; e.clear(); clearing = false }
                }
            })
        }

        fun tool(label: String, action: () -> Unit) = Button(this).apply {
            text = label; isAllCaps = false; textSize = 14f; setTextColor(Color.WHITE)
            background = GradientDrawable().apply { setColor(Color.parseColor("#E61F2937")); cornerRadius = dp(14).toFloat() }
            stateListAnimator = null
            setPadding(dp(16), 0, dp(16), 0)
            minHeight = 0; minimumHeight = 0; minWidth = 0; minimumWidth = 0
            layoutParams = LinearLayout.LayoutParams(-2, dp(48)).apply { marginEnd = dp(8) }
            setOnClickListener { action() }
        }
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; setPadding(dp(8), dp(6), dp(8), dp(10)) }
        row.addView(tool(t("Keyboard")) { showKeyboard() })
        modeButton = tool("Touchpad") {
            macView.touchpad = !macView.touchpad
            modeButton.text = if (macView.touchpad) "Touchpad" else t("Direct")
            macView.invalidate()
        }
        row.addView(modeButton)
        panButton = tool(t("Pan off")) {
            macView.panMode = !macView.panMode
            panButton.text = if (macView.panMode) t("Pan on") else t("Pan off")
        }
        row.addView(panButton)
        row.addView(tool(t("Fit")) { macView.resetZoom() })
        row.addView(tool("Esc") { key("escape") })
        row.addView(tool("Tab") { key("tab") })
        cmdButton = tool(t("⌘ off")) { cmd = !cmd; cmdButton.text = if (cmd) t("⌘ on") else t("⌘ off") }
        row.addView(cmdButton)
        row.addView(tool(t("Copy")) { key("c", "cmd") })
        row.addView(tool(t("Paste")) { key("v", "cmd") })
        row.addView(tool(t("Switch app")) { key("tab", "cmd") })
        row.addView(tool("←") { key("left") })
        row.addView(tool("↑") { key("up") })
        row.addView(tool("↓") { key("down") })
        row.addView(tool("→") { key("right") })
        row.addView(tool(t("Close")) { finish() })
        bar = HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false; addView(row) }

        barToggle = TextView(this).apply {
            text = "▾"; textSize = 20f; setTextColor(Color.WHITE); gravity = Gravity.CENTER
            background = GradientDrawable().apply { setColor(Color.parseColor("#B31F2937")); cornerRadius = dp(20).toFloat() }
            setOnClickListener {
                val show = bar.visibility != View.VISIBLE
                bar.visibility = if (show) View.VISIBLE else View.GONE
                text = if (show) "▾" else "▴"
            }
        }

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(macView, FrameLayout.LayoutParams(-1, -1))
            addView(typeBox, FrameLayout.LayoutParams(dp(2), dp(2)))
            addView(bar, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM))
            addView(barToggle, FrameLayout.LayoutParams(dp(44), dp(40), Gravity.TOP or Gravity.END).apply { setMargins(0, dp(8), dp(8), 0) })
        }
        setContentView(root)
        hideBars()
        startFrames()
    }

    private fun hideBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.hide(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        }
    }

    private fun showKeyboard() {
        typeBox.requestFocus()
        getSystemService(InputMethodManager::class.java).showSoftInput(typeBox, InputMethodManager.SHOW_FORCED)
    }

    private fun typed(t: String) {
        if (cmd && t.length == 1 && t[0].isLetter()) {
            key(t.lowercase(), "cmd")
            cmd = false; cmdButton.text = t("⌘ off")
            return
        }
        val parts = t.split("\n")
        parts.forEachIndexed { i, part ->
            if (part.isNotEmpty()) send(JSONObject().put("type", "text").put("text", part))
            if (i < parts.size - 1) key("return")
        }
    }

    private fun key(name: String, vararg mods: String) {
        val o = JSONObject().put("type", "key").put("key", name)
        if (mods.isNotEmpty()) o.put("mods", JSONArray(mods.toList()))
        send(o)
    }

    private fun send(o: JSONObject) {
        val skippable = o.optString("type") == "scroll" || o.optString("action") == "drag" || o.optString("action") == "move"
        if (skippable && queued.get() > 8) return
        queued.incrementAndGet()
        io.execute {
            try {
                val c = URL("http://$host:$port/input").openConnection() as HttpURLConnection
                c.requestMethod = "POST"; c.doOutput = true
                c.connectTimeout = 3000; c.readTimeout = 3000
                c.setRequestProperty("Authorization", "Bearer $token")
                c.setRequestProperty("Content-Type", "application/json")
                c.outputStream.use { it.write(o.toString().toByteArray()) }
                val code = c.responseCode
                if (code == 403) runOnUiThread { Toast.makeText(this, t("Your Mac is view only, or Accessibility isn't allowed on it."), Toast.LENGTH_SHORT).show() }
                if (code == 401) stopWith(t("Your Mac stopped sharing."))
                c.disconnect()
            } catch (_: Exception) {
            } finally { queued.decrementAndGet() }
        }
    }

    private fun stopWith(msg: String) {
        if (!running) return
        running = false
        runOnUiThread { Toast.makeText(this, msg, Toast.LENGTH_LONG).show(); finish() }
    }

    private fun startFrames() {
        Thread {
            var seq = 0L
            var fails = 0
            while (running) {
                try {
                    val c = URL("http://$host:$port/frame?after=$seq").openConnection() as HttpURLConnection
                    c.connectTimeout = 4000; c.readTimeout = 10000
                    c.setRequestProperty("Authorization", "Bearer $token")
                    val code = c.responseCode
                    if (code == 200) {
                        seq = c.getHeaderField("X-Seq")?.toLongOrNull() ?: seq
                        val bytes = c.inputStream.use { it.readBytes() }
                        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        if (bmp != null) runOnUiThread { macView.setBitmap(bmp) }
                        fails = 0
                    } else if (code == 204) {
                        fails = 0
                    } else if (code == 401 || code == 403) {
                        c.disconnect(); stopWith(t("Your Mac stopped sharing.")); break
                    }
                    c.disconnect()
                } catch (e: Exception) {
                    fails++
                    if (fails >= 6) { stopWith(t("Can't reach your Mac. Is it on the same Wi-Fi?")); break }
                    try { Thread.sleep(700) } catch (_: InterruptedException) {}
                }
            }
        }.start()
    }

    /** Leaving the screen stops fetching pictures, which saves battery on both devices. */
    override fun onStop() {
        running = false
        super.onStop()
        finish()
    }

    override fun onDestroy() {
        running = false
        io.shutdown()
        super.onDestroy()
    }
}

/** Draws the Mac screen with zoom and pan, and turns touches into mouse actions. */
class MacView(ctx: Context, private val send: (JSONObject) -> Unit) : View(ctx) {
    var touchpad = true
    var panMode = false
    private var bmp: Bitmap? = null
    private var zoom = 1f
    private var offX = 0f
    private var offY = 0f
    private var cx = 0.5
    private var cy = 0.5
    private val dest = RectF()
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
    private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 3f; color = Color.WHITE }
    private val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#2563EB") }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.GRAY; textSize = 42f; textAlign = Paint.Align.CENTER }
    private val density = resources.displayMetrics.density
    private val slop = 10 * density
    private val handler = Handler(Looper.getMainLooper())

    private var downX = 0f
    private var downY = 0f
    private var lastX = 0f
    private var lastY = 0f
    private var moved = false
    private var multi = false
    private var maxPointers = 1
    private var holding = false
    private var dragging = false
    private var longFired = false
    private var lastTap = 0L
    private var lastTapX = 0f
    private var lastTapY = 0f
    private var lastSent = 0L
    private var lastZoomAt = 0L
    private var lastCx = 0f
    private var lastCy = 0f
    private var twoDownAt = 0L
    private var twoTravel = 0f

    fun setBitmap(b: Bitmap) { bmp = b; invalidate() }

    fun resetZoom() { zoom = 1f; offX = 0f; offY = 0f; invalidate() }

    private fun layoutDest() {
        val b = bmp ?: return
        val s0 = min(width / b.width.toFloat(), height / b.height.toFloat())
        val w = b.width * s0 * zoom
        val h = b.height * s0 * zoom
        val maxX = max(0f, (w - width) / 2)
        val maxY = max(0f, (h - height) / 2)
        offX = offX.coerceIn(-maxX, maxX)
        offY = offY.coerceIn(-maxY, maxY)
        val left = (width - w) / 2 + offX
        val top = (height - h) / 2 + offY
        dest.set(left, top, left + w, top + h)
    }

    override fun onDraw(c: Canvas) {
        c.drawColor(Color.BLACK)
        val b = bmp
        if (b == null) { c.drawText(t("Connecting to your Mac…"), width / 2f, height / 2f, textPaint); return }
        layoutDest()
        c.drawBitmap(b, null, dest, paint)
        if (touchpad) {
            val px = dest.left + (cx * dest.width()).toFloat()
            val py = dest.top + (cy * dest.height()).toFloat()
            c.drawCircle(px, py, 9 * density, ringPaint)
            c.drawCircle(px, py, 3 * density, dotPaint)
        }
    }

    private fun clamp01(v: Double) = v.coerceIn(0.0, 1.0)

    private fun toNorm(x: Float, y: Float): Pair<Double, Double>? {
        layoutDest()
        if (dest.width() <= 0f) return null
        return Pair(clamp01(((x - dest.left) / dest.width()).toDouble()), clamp01(((y - dest.top) / dest.height()).toDouble()))
    }

    private fun mouseAt(action: String, nx: Double, ny: Double) =
        send(JSONObject().put("type", "mouse").put("action", action).put("x", nx).put("y", ny))

    private fun mousePx(action: String, x: Float, y: Float) { toNorm(x, y)?.let { mouseAt(action, it.first, it.second) } }

    private fun applyZoom(f: Float, fx: Float, fy: Float) {
        val nz = (zoom * f).coerceIn(1f, 6f)
        val r = nz / zoom
        val vx = fx - (width / 2f + offX)
        val vy = fy - (height / 2f + offY)
        offX = fx - vx * r - width / 2f
        offY = fy - vy * r - height / 2f
        zoom = nz
    }

    private val scaleDetector = ScaleGestureDetector(ctx, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        private var lfx = 0f
        private var lfy = 0f
        override fun onScaleBegin(d: ScaleGestureDetector): Boolean { lfx = d.focusX; lfy = d.focusY; return true }
        override fun onScale(d: ScaleGestureDetector): Boolean {
            if (abs(d.scaleFactor - 1f) > 0.004f) {
                applyZoom(d.scaleFactor, d.focusX, d.focusY)
                lastZoomAt = SystemClock.uptimeMillis()
            }
            if (SystemClock.uptimeMillis() - lastZoomAt < 150) { offX += d.focusX - lfx; offY += d.focusY - lfy }
            lfx = d.focusX; lfy = d.focusY
            layoutDest(); invalidate()
            return true
        }
    })

    private val longPress = Runnable {
        if (moved || multi || panMode) return@Runnable
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        if (touchpad) { holding = true; mouseAt("down", cx, cy) }
        else { longFired = true; mousePx("rclick", downX, downY) }
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        scaleDetector.onTouchEvent(e)
        val now = SystemClock.uptimeMillis()
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = e.x; downY = e.y; lastX = e.x; lastY = e.y
                moved = false; multi = false; maxPointers = 1
                holding = false; dragging = false; longFired = false
                handler.postDelayed(longPress, 500)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                multi = true
                maxPointers = max(maxPointers, e.pointerCount)
                handler.removeCallbacks(longPress)
                if (holding) { mouseAt("up", cx, cy); holding = false }
                if (dragging) { mousePx("up", lastX, lastY); dragging = false }
                lastCx = (e.getX(0) + e.getX(1)) / 2; lastCy = (e.getY(0) + e.getY(1)) / 2
                twoDownAt = now; twoTravel = 0f
            }
            MotionEvent.ACTION_MOVE -> {
                if (e.pointerCount >= 2) {
                    val mx = (e.getX(0) + e.getX(1)) / 2
                    val my = (e.getY(0) + e.getY(1)) / 2
                    val dx = mx - lastCx
                    val dy = my - lastCy
                    twoTravel += hypot(dx, dy)
                    val zooming = now - lastZoomAt < 150
                    if (!zooming && now - lastSent > 40 && (abs(dx) > 1 || abs(dy) > 1)) {
                        send(JSONObject().put("type", "scroll").put("dx", (dx * 1.6f).toDouble()).put("dy", (dy * 1.6f).toDouble()))
                        lastSent = now
                    }
                    lastCx = mx; lastCy = my
                } else if (!multi) {
                    oneFinger(e, now)
                }
            }
            MotionEvent.ACTION_UP -> {
                handler.removeCallbacks(longPress)
                finish(e, now)
            }
            MotionEvent.ACTION_CANCEL -> {
                handler.removeCallbacks(longPress)
                if (holding) mouseAt("up", cx, cy)
                if (dragging) mousePx("up", e.x, e.y)
                holding = false; dragging = false
            }
        }
        return true
    }

    private fun oneFinger(e: MotionEvent, now: Long) {
        if (!moved && hypot(e.x - downX, e.y - downY) <= slop) return
        if (!moved) {
            moved = true
            handler.removeCallbacks(longPress)
            if (!panMode && !touchpad) { dragging = true; mousePx("down", downX, downY) }
        }
        val dx = e.x - lastX
        val dy = e.y - lastY
        lastX = e.x; lastY = e.y
        when {
            panMode -> { offX += dx; offY += dy; layoutDest(); invalidate() }
            touchpad -> {
                layoutDest()
                if (dest.width() > 0f) {
                    cx = clamp01(cx + dx / dest.width() * 1.8)
                    cy = clamp01(cy + dy / dest.height() * 1.8)
                }
                invalidate()
                if (now - lastSent > 25) { mouseAt(if (holding) "drag" else "move", cx, cy); lastSent = now }
            }
            else -> if (now - lastSent > 30) { mousePx("drag", e.x, e.y); lastSent = now }
        }
    }

    private fun finish(e: MotionEvent, now: Long) {
        if (multi) {
            // a quick two-finger tap is a right-click
            if (maxPointers == 2 && twoTravel < 20 * density && now - twoDownAt < 300 && now - lastZoomAt > 400) {
                if (touchpad) mouseAt("rclick", cx, cy) else mousePx("rclick", lastCx, lastCy)
            }
            multi = false
            return
        }
        if (holding) { mouseAt("up", cx, cy); holding = false; return }
        if (dragging) { mousePx("drag", e.x, e.y); mousePx("up", e.x, e.y); dragging = false; return }
        if (moved || longFired || panMode) return
        val second = SystemClock.uptimeMillis() - lastTap < 350 && hypot(e.x - lastTapX, e.y - lastTapY) < 60 * density
        val action = if (second) "click2" else "click"
        if (touchpad) mouseAt(action, cx, cy) else mousePx(action, e.x, e.y)
        lastTap = if (second) 0 else SystemClock.uptimeMillis()
        lastTapX = e.x; lastTapY = e.y
    }
}

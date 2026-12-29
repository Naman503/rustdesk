package com.carriez.flutter_hbb

import android.accessibilityservice.AccessibilityServiceInfo
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Insets
import android.media.AudioManager
import android.media.AudioRecordingConfiguration
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.view.WindowInsetsAnimationControlListener
import android.view.WindowInsetsAnimationController
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Lets Wispr Flow write to the Mac without a keyboard in the way. Its floating button shows
 * only while a text field is focused and a keyboard is on the screen; it doesn't ask whether
 * anybody can see that keyboard. So once asked for (`start`), an unseen field takes the focus
 * and the phone's keyboard opens as good as transparent and mostly below the edge. As soon
 * as the user talks it goes: Flow's button stays while it listens and writes. What it wrote
 * goes to the Mac. Main thread only.
 */
object FlowField {
    private const val FLOW = "com.wispr.flowapp"
    /** An app may write in several steps. */
    private const val SETTLE_MS = 300L
    /** Time to tap Flow's button. The unseen keyboard takes the touches near the bottom. */
    private const val ARMED_MS = 8000L
    /** Time for the text to arrive after talking. */
    private const val WRITING_MS = 25000L
    /** The writer may look whether its text arrived, and write again if it's gone. */
    private const val LEAVE_MS = 4000L
    private const val SIZE_DP = 48
    /** Of the keyboard's height; Flow wants to see 0.3 of it. */
    private const val SHOWN = 0.34f
    /** Fully transparent, Android counts it as closed. */
    private const val FAINT = 0.01f

    private enum class State { IDLE, ARMED, SPEAKING, WRITING }

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var view: Field? = null
    private var state = State.IDLE
        set(v) {
            if (field == v) return
            field = v
            channel?.invokeMethod("state", v.name.lowercase())
        }
    /** What of the field's text is on the Mac already. */
    private var sent = ""
    private var clearing = false
    private var wasBlocked = false
    private var keyboard: WindowInsetsAnimationController? = null
    private var cancel: CancellationSignal? = null

    private val settle = Runnable { send() }
    private val over = Runnable { stop() }
    private val showOthers = Runnable { hideInsets(false) }

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        stop()
        view = null
        this.activity = activity
        channel = MethodChannel(messenger, "phone_flow").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "available" -> result.success(available())
                    "start" -> result.success(start())
                    "stop" -> { stop(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach(activity: Activity) {
        if (this.activity !== activity) return
        stop()
        view = null
        this.activity = null
        channel = null
    }

    private fun available(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
        try {
            activity?.packageManager?.getApplicationInfo(FLOW, 0)?.enabled == true
        } catch (_: PackageManager.NameNotFoundException) { false }

    private fun flutter(): View? = activity?.findViewById(FlutterActivity.FLUTTER_VIEW_ID)
    private fun audio() = activity?.getSystemService(AudioManager::class.java)

    /** Without its Accessibility permission it sees no field and shows nothing. */
    private fun allowed(): Boolean =
        activity?.getSystemService(AccessibilityManager::class.java)
            ?.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            ?.any { it.resolveInfo?.serviceInfo?.packageName == FLOW } == true

    /** Null when it's on its way, else what is wrong. */
    private fun start(): String? {
        val a = activity ?: return "missing"
        if (!available() || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return "missing"
        stop()
        if (!allowed()) return "off"
        val f = view ?: Field(a).also {
            val size = (SIZE_DP * a.resources.displayMetrics.density).toInt()
            a.addContentView(it, FrameLayout.LayoutParams(size, size, Gravity.TOP or Gravity.START))
            view = it
        }
        f.visibility = View.VISIBLE
        // The app keeps keyboards away with this one.
        val block = WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM
        wasBlocked = a.window.attributes.flags and block != 0
        a.window.clearFlags(block)
        hideInsets(true)
        f.requestFocus()
        state = State.ARMED
        audio()?.registerAudioRecordingCallback(recording, main)
        main.postDelayed(over, ARMED_MS)
        // Once the window may have a keyboard.
        f.postDelayed({ if (state == State.ARMED && f.isFocused) openUnseen(a) }, 100)
        return null
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun openUnseen(a: Activity) {
        val signal = CancellationSignal().also { cancel = it }
        a.window.insetsController?.controlWindowInsetsAnimation(
            WindowInsets.Type.ime(), -1, null, signal,
            object : WindowInsetsAnimationControlListener {
                override fun onReady(c: WindowInsetsAnimationController, types: Int) {
                    if (state != State.ARMED || cancel !== signal) { c.finish(false); return }
                    keyboard = c
                    val part = Math.ceil((c.shownStateInsets.bottom * SHOWN).toDouble()).toInt()
                    c.setInsetsAndAlpha(Insets.of(0, 0, 0, part), FAINT, 0.5f)
                }
                override fun onFinished(c: WindowInsetsAnimationController) { if (keyboard === c) keyboard = null }
                override fun onCancelled(c: WindowInsetsAnimationController?) {
                    if (keyboard === c) keyboard = null
                    // Something else took the keyboard, and may show it for real.
                    if (state == State.ARMED && cancel === signal) stop()
                }
            })
    }

    private fun closeUnseen() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val c = keyboard
        val signal = cancel
        keyboard = null
        cancel = null
        if (c != null && c.isReady) c.finish(false) else signal?.cancel()
        // Android would still count it as open, and Back would go to it.
        view?.let { it.context.getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(it.windowToken, 0) }
        // Not its closing either.
        main.postDelayed(showOthers, 500)
    }

    /** The app's own things needn't make room for a keyboard nobody sees. */
    private fun hideInsets(hide: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        main.removeCallbacks(showOthers)
        val root = activity?.findViewById<View>(android.R.id.content) ?: return
        if (!hide) {
            root.setOnApplyWindowInsetsListener(null)
            root.setWindowInsetsAnimationCallback(null)
            root.requestApplyInsets()
            return
        }
        root.setOnApplyWindowInsetsListener { v, i ->
            v.onApplyWindowInsets(
                WindowInsets.Builder(i).setInsets(WindowInsets.Type.ime(), Insets.NONE)
                    .setVisible(WindowInsets.Type.ime(), false).build()
            )
        }
        root.setWindowInsetsAnimationCallback(
            object : WindowInsetsAnimation.Callback(DISPATCH_MODE_STOP) {
                override fun onProgress(i: WindowInsets, r: MutableList<WindowInsetsAnimation>) = i
            })
    }

    private val recording = object : AudioManager.AudioRecordingCallback() {
        override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>?) {
            val on = !configs.isNullOrEmpty()
            if (on && state == State.ARMED) {
                main.removeCallbacks(over)
                state = State.SPEAKING
                closeUnseen()
            } else if (!on && state == State.SPEAKING) {
                state = State.WRITING
                main.removeCallbacks(over)
                main.postDelayed(over, WRITING_MS)
            }
        }
    }

    /** Also sends what is there already. */
    private fun stop() {
        main.removeCallbacks(over)
        main.removeCallbacks(settle)
        if (state == State.IDLE) return
        if (state != State.ARMED) send(last = true)
        audio()?.unregisterAudioRecordingCallback(recording)
        state = State.IDLE
        closeUnseen()
        empty()
        if (wasBlocked) activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM)
        wasBlocked = false
        val f = view ?: return
        val focused = f.isFocused
        f.visibility = View.GONE
        if (focused) flutter()?.requestFocus()
    }

    private fun changed() {
        if (clearing || state == State.IDLE) return
        // Nobody has spoken yet: a finger on the unseen keyboard, which also offers to paste
        // what was copied. None of that may reach the Mac.
        if (state == State.ARMED) { empty(); return }
        main.removeCallbacks(settle)
        main.postDelayed(settle, SETTLE_MS)
    }

    private fun send(last: Boolean = false) {
        val text = view?.text?.toString() ?: return
        // Written after what was there, or in place of it. Taking away sends nothing.
        val new = when {
            text.startsWith(sent) -> text.substring(sent.length)
            sent.startsWith(text) -> ""
            else -> text
        }
        sent = text
        if (new.isNotBlank()) channel?.invokeMethod("text", new.trim())
        if (last || text.isEmpty() || state == State.SPEAKING) return
        main.removeCallbacks(over)
        main.postDelayed(over, LEAVE_MS)
    }

    private fun empty() {
        clearing = true
        view?.text?.clear()
        clearing = false
        sent = ""
    }

    @SuppressLint("AppCompatCustomView", "ViewConstructor")
    private class Field(a: Activity) : EditText(a) {
        init {
            showSoftInputOnFocus = false
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_FLAG_NO_FULLSCREEN or
                EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            contentDescription = "Text for the Mac"
            background = null
            isCursorVisible = false
            isLongClickable = false
            setTextColor(Color.TRANSPARENT)
            setPadding(0, 0, 0, 0)
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun afterTextChanged(s: Editable?) = changed()
            })
        }

        /** Touches are for the picture underneath. */
        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent?) = false

        /** A real keyboard is for the Mac, shortcuts too. */
        override fun dispatchKeyEvent(event: KeyEvent): Boolean =
            flutter()?.dispatchKeyEvent(event) ?: super.dispatchKeyEvent(event)
    }
}

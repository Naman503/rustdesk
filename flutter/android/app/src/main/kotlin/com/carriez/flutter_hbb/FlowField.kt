package com.carriez.flutter_hbb

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * An unseen, focused text field that never opens the keyboard. Dictation apps that float
 * over others (Wispr Flow) show their button only while there is a field to write into;
 * what they write here goes to the Mac. Main thread only.
 */
object FlowField {
    /** An app may write in several steps. */
    private const val SETTLE_MS = 300L
    /** The writer may look whether its text arrived, and write again if it's gone. */
    private const val CLEAR_MS = 4000L
    private const val REFOCUS_MS = 600L
    private const val SIZE_DP = 48

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var field: Field? = null
    private var wanted = false
    private var clearing = false
    /** What of the field's text is on the Mac already. */
    private var sent = ""

    private val settle = Runnable { send() }
    private val clear = Runnable { empty() }
    private val refocus = Runnable { focus() }

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        hide()
        field = null
        this.activity = activity
        channel = MethodChannel(messenger, "phone_flow").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "show" -> { show(); result.success(null) }
                    "hide" -> { hide(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach(activity: Activity) {
        if (this.activity !== activity) return
        hide()
        field = null
        this.activity = null
        channel = null
    }

    private fun flutter(): View? = activity?.findViewById(FlutterActivity.FLUTTER_VIEW_ID)

    private fun show() {
        val a = activity ?: return
        wanted = true
        if (field == null) {
            val size = (SIZE_DP * a.resources.displayMetrics.density).toInt()
            field = Field(a).also {
                a.addContentView(
                    it, FrameLayout.LayoutParams(size, size, Gravity.BOTTOM or Gravity.START)
                )
            }
        }
        field?.visibility = View.VISIBLE
        focus()
    }

    private fun hide() {
        val was = wanted
        wanted = false
        main.removeCallbacks(refocus)
        main.removeCallbacks(settle)
        if (was) send()
        empty()
        val f = field ?: return
        val focused = f.isFocused
        f.visibility = View.GONE
        if (focused) flutter()?.requestFocus()
    }

    private fun focus() {
        val f = field ?: return
        main.removeCallbacks(refocus)
        if (!wanted || f.isFocused) return
        // The app's own fields (chat, a password) come first.
        val typing = flutter()?.isFocused == true &&
            f.context.getSystemService(InputMethodManager::class.java)?.isAcceptingText == true
        if (typing || !f.requestFocus()) main.postDelayed(refocus, REFOCUS_MS)
    }

    private fun changed() {
        if (clearing) return
        main.removeCallbacks(settle)
        main.removeCallbacks(clear)
        main.postDelayed(settle, SETTLE_MS)
    }

    private fun send() {
        val text = field?.text?.toString() ?: return
        // Written after what was there, or in place of it. Taking away sends nothing.
        val new = when {
            text.startsWith(sent) -> text.substring(sent.length)
            sent.startsWith(text) -> ""
            else -> text
        }
        sent = text
        if (new.isNotBlank()) channel?.invokeMethod("text", new.trim())
        main.removeCallbacks(clear)
        if (text.isNotEmpty()) main.postDelayed(clear, CLEAR_MS)
    }

    private fun empty() {
        main.removeCallbacks(clear)
        clearing = true
        field?.text?.clear()
        clearing = false
        sent = ""
    }

    @SuppressLint("AppCompatCustomView", "ViewConstructor")
    private class Field(a: Activity) : EditText(a) {
        init {
            showSoftInputOnFocus = false
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
            imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_FLAG_NO_FULLSCREEN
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
            setOnFocusChangeListener { _, has ->
                main.removeCallbacks(refocus)
                if (!has && wanted) main.postDelayed(refocus, REFOCUS_MS)
            }
        }

        /** Touches are for the picture underneath. */
        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent?) = false

        /** A real keyboard is for the Mac, shortcuts too. */
        override fun dispatchKeyEvent(event: KeyEvent): Boolean =
            flutter()?.dispatchKeyEvent(event) ?: super.dispatchKeyEvent(event)
    }
}

package com.xycz.simple_live_tv

import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var appWindowChannel: MethodChannel? = null
    private var imeChannel: MethodChannel? = null
    private var lastWindowState: Map<String, Any>? = null
    private var keyEventChannel: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val longPressRunnables = HashMap<Int, Runnable>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        appWindowChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_WINDOW_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "finishAndRemoveTask" -> {
                        val finishing = try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                finishAndRemoveTask()
                            } else {
                                finish()
                            }
                            isFinishing
                        } catch (_: Throwable) {
                            false
                        }
                        result.success(finishing)
                    }

                    "getWindowState" -> result.success(buildWindowState())
                    else -> result.notImplemented()
                }
            }
        }
        imeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            IME_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "showKeyboard" -> {
                        showKeyboardFallback()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        emitWindowState(force = true)
        keyEventChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            KEY_EVENT_CHANNEL,
        )
    }

    /**
     * 长按检测放在原生 Activity 层，而不是 Dart 的 Timer：
     * 这里直接接收系统标准化后的 KeyEvent，只在真正 ACTION_DOWN 时启动、
     * 真正 ACTION_UP 时取消，不依赖 Flutter 对 Down/Repeat/Up 的二次分类，
     * 也不依赖遥控器是否上报 repeat，因此在定制/红外盒子上行为一致。
     * 到点只回调一次，由 Flutter 侧按当前焦点决定具体动作。
     */
    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (event != null && isWatchedKey(keyCode) && event.repeatCount == 0) {
            scheduleLongPress(keyCode)
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (isWatchedKey(keyCode)) {
            cancelLongPress(keyCode)
        }
        return super.onKeyUp(keyCode, event)
    }

    private fun scheduleLongPress(keyCode: Int) {
        cancelLongPress(keyCode)
        val runnable = Runnable {
            longPressRunnables.remove(keyCode)
            keyEventChannel?.invokeMethod(
                "onLongPress",
                mapOf("keyCode" to keyCode),
            )
        }
        longPressRunnables[keyCode] = runnable
        mainHandler.postDelayed(
            runnable,
            ViewConfiguration.getLongPressTimeout().toLong(),
        )
    }

    private fun cancelLongPress(keyCode: Int) {
        longPressRunnables.remove(keyCode)?.let { mainHandler.removeCallbacks(it) }
    }

    private fun isWatchedKey(keyCode: Int): Boolean = when (keyCode) {
        KeyEvent.KEYCODE_DPAD_LEFT,
        KeyEvent.KEYCODE_DPAD_RIGHT,
        KeyEvent.KEYCODE_DPAD_CENTER,
        KeyEvent.KEYCODE_ENTER,
        KeyEvent.KEYCODE_NUMPAD_ENTER,
        KeyEvent.KEYCODE_SPACE -> true
        else -> false
    }

    /**
     * 部分 TV ROM 会取消/忽略 Flutter 引擎的 TextInput.show 请求
     * （ImeTracker 记录 onCancelled/onFailed），表现为输入框聚焦但软键盘
     * 永远不弹出。这里在原生层逐级兜底：
     * 1) 窗口软输入模式设为 STATE_ALWAYS_VISIBLE；
     * 2) 对当前焦点视图 showSoftInput；
     * 3) 延迟检查 IME 仍未接受文本时，用 toggleSoftInput(SHOW_FORCED) 强制唤起。
     */
    private fun showKeyboardFallback() {
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        val view = window.decorView.findFocus() ?: window.decorView
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        if (!imm.isActive(view)) {
            imm.restartInput(view)
        }
        imm.showSoftInput(view, InputMethodManager.SHOW_IMPLICIT)
        view.postDelayed({
            try {
                if (!imm.isAcceptingText) {
                    @Suppress("DEPRECATION")
                    imm.toggleSoftInput(InputMethodManager.SHOW_FORCED, 0)
                }
            } catch (_: Throwable) {
            }
        }, 250)
    }

    override fun onResume() {
        super.onResume()
        emitWindowState()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        emitWindowState()
    }

    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean) {
        super.onMultiWindowModeChanged(isInMultiWindowMode)
        emitWindowState()
    }

    override fun onMultiWindowModeChanged(
        isInMultiWindowMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        emitWindowState()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode)
        emitWindowState()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        emitWindowState()
    }

    private fun emitWindowState(force: Boolean = false) {
        val channel = appWindowChannel ?: return
        val state = buildWindowState()
        if (!force && state == lastWindowState) {
            return
        }
        lastWindowState = state
        runOnUiThread {
            channel.invokeMethod("windowStateChanged", state)
        }
    }

    private fun buildWindowState(): Map<String, Any> {
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            isInPictureInPictureMode
        val inMultiWindow = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
            isInMultiWindowMode
        return mapOf(
            "inPip" to inPip,
            "inMultiWindow" to inMultiWindow,
            "isFreeform" to isFreeformWindow(inPip, inMultiWindow),
        )
    }

    private fun isFreeformWindow(inPip: Boolean, inMultiWindow: Boolean): Boolean {
        if (inPip) {
            return false
        }

        val reflectedMode = try {
            val windowConfiguration = resources.configuration.javaClass
                .getMethod("getWindowConfiguration")
                .invoke(resources.configuration)
            windowConfiguration?.javaClass
                ?.getMethod("getWindowingMode")
                ?.invoke(windowConfiguration) as? Int
        } catch (_: Throwable) {
            null
        }
        if (reflectedMode != null) {
            return reflectedMode == WINDOWING_MODE_FREEFORM
        }

        if (!inMultiWindow) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val current = windowManager.currentWindowMetrics.bounds
            val maximum = windowManager.maximumWindowMetrics.bounds
            return current.width() < maximum.width() &&
                current.height() < maximum.height()
        }
        return false
    }

    companion object {
        private const val APP_WINDOW_CHANNEL = "simple_live_tv/app_window"
        private const val IME_CHANNEL = "simple_live_tv/ime"
        private const val KEY_EVENT_CHANNEL = "simple_live_tv/key_event"
        private const val WINDOWING_MODE_FREEFORM = 5
    }
}

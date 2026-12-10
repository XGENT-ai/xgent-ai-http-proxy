package com.follow.clash

import android.app.Activity
import android.app.AlertDialog
import android.content.Context.MODE_PRIVATE
import android.content.Intent
import android.os.Bundle
import com.follow.clash.common.GlobalState
import com.follow.clash.common.QuickAction
import com.follow.clash.common.R as CommonR
import com.follow.clash.common.action
import com.follow.clash.common.shortcutId
import kotlinx.coroutines.launch
import org.json.JSONObject

// External apps (Tasker-like automation) reach the VPN only through this
// exported entry; every invocation shows the dialog and the user's positive
// answer is what submits the action.
class QuickActionConfirmActivity : Activity() {
    private var dialog: AlertDialog? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        confirm(intent)
    }

    // A caller that repeats an action before this instance is gone reaches it here, not onCreate.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        confirm(intent)
    }

    private fun confirm(intent: Intent) {
        val action = QuickAction.entries.firstOrNull { it.action == intent.action } ?: run {
            finish()
            return
        }
        if (dialog?.isShowing == true) {
            return
        }
        // A lifecycle callback is not user intent (C-3): cancel, back and
        // outside touches dismiss without running the action.
        dialog = AlertDialog.Builder(this)
            .setTitle(CommonR.string.app_name)
            .setMessage(confirmLabel(action))
            .setPositiveButton(android.R.string.ok) { _, _ ->
                GlobalState.launch {
                    when (action) {
                        QuickAction.START -> ServiceState.handleStartAction()
                        QuickAction.STOP -> ServiceState.handleStopAction()
                        QuickAction.TOGGLE -> ServiceState.handleToggleAction()
                    }
                }
            }
            .setOnDismissListener { finish() }
            .show()
    }

    private fun confirmLabel(action: QuickAction): String {
        val json = getSharedPreferences(CONFIRM_PREFERENCES, MODE_PRIVATE)
            .getString(CONFIRM_LABELS, null)
        val label = json?.let {
            runCatching { JSONObject(it).optString(action.shortcutId) }.getOrNull()
        }
        return label?.takeIf { it.isNotEmpty() } ?: getString(action.confirmStringRes)
    }

    private val QuickAction.confirmStringRes: Int
        get() = when (this) {
            QuickAction.START -> CommonR.string.quick_action_confirm_start
            QuickAction.STOP -> CommonR.string.quick_action_confirm_stop
            QuickAction.TOGGLE -> CommonR.string.quick_action_confirm_toggle
        }

    companion object {
        const val CONFIRM_PREFERENCES = "quick_action_confirm"
        const val CONFIRM_LABELS = "labels"
    }
}

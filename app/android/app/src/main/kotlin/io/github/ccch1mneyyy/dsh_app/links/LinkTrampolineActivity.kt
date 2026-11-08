package io.github.ccch1mneyyy.dsh_app.links

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import io.github.ccch1mneyyy.dsh_app.MainActivity

/**
 * Receives `dshgo://` links and opened `.dshgo` files (the manifest's intent filters sit here,
 * not on MainActivity; shared ones go through share/ShareActivity) and hands them to the app's
 * own task.
 *
 * Apps like WeChat start a VIEW activity inside their own task, without
 * FLAG_ACTIVITY_NEW_TASK; aimed at MainActivity that would create a second Flutter activity
 * there. Forwarding with NEW_TASK | SINGLE_TOP brings the existing MainActivity forward and
 * delivers the link through onNewIntent, or starts the app with it.
 *
 * CLEAR_TOP was deliberately removed: on some OEM builds (observed on HyperOS 2.0 /
 * Android 14) NEW_TASK | CLEAR_TOP | SINGLE_TOP makes ActivityStarter return
 * START_TASK_TO_FRONT (2) instead of START_DELIVERED_TO_TOP (3) — the task is merely
 * brought to the front and onNewIntent is never called, so the callback link is lost.
 * MainActivity keeps a direct fallback (LinksPlugin.deliverFromHost) for the same case.
 * Read access to an opened `content:` URI is passed on with the intent.
 */
class LinkTrampolineActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val forward = Intent(intent).apply {
            setClass(this@LinkTrampolineActivity, MainActivity::class.java)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_GRANT_READ_URI_PERMISSION
        }
        try {
            startActivity(forward)
        } catch (_: Exception) {
            // Nothing to hand over to: the link is dropped.
        }
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}

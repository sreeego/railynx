package com.railynx.smsbridge

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony

/**
 * Catches the train-status reply from 139 and parks it where Flutter's
 * shared_preferences can read it (file "FlutterSharedPreferences", keys
 * prefixed "flutter."). No MainActivity changes needed.
 *
 * PRIVACY: anything that is not a "TRAIN RUNNING STATUS" reply is ignored and
 * never stored -- this does not read or keep the user's other messages.
 * A manifest-registered receiver also works when the app is in the background
 * or the screen is off, which matters for a user who is waiting for the reply.
 */
class SmsReplyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
        if (parts.isEmpty()) return

        // A long (multipart) SMS arrives as ONE broadcast holding every part, in order.
        val body = parts.joinToString("") { it.messageBody ?: "" }
        if (!body.contains("TRAIN RUNNING STATUS", ignoreCase = true)) return

        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .edit()
            .putString("flutter.railynx_last_reply", body)
            .putString("flutter.railynx_last_reply_ts", System.currentTimeMillis().toString())
            .apply()
    }
}

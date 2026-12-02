package com.railnav.rssi_logger_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony

class SmsReceiver : BroadcastReceiver() {

    override fun onReceive(
        context: Context,
        intent: Intent
    ) {
        if (
            intent.action !=
            Telephony.Sms.Intents.SMS_RECEIVED_ACTION
        ) {
            return
        }

        val messages =
            Telephony.Sms.Intents
                .getMessagesFromIntent(intent)

        if (messages.isNullOrEmpty()) {
            return
        }

        val sender =
            messages.firstOrNull()
                ?.displayOriginatingAddress
                ?.filter { it.isDigit() }
                ?: return

        // Accept 139 and formatted variants ending in 139.
        if (!sender.endsWith("139")) {
            return
        }

        val prefs =
            context.getSharedPreferences(
                "railynx_sms",
                Context.MODE_PRIVATE
            )

        if (
            !prefs.getBoolean(
                "waiting_for_reply",
                false
            )
        ) {
            return
        }

        val body =
            messages
                .joinToString("") {
                    it.messageBody ?: ""
                }
                .trim()

        if (body.isEmpty()) {
            return
        }

        MainActivity.emitSmsReply(
            context,
            body
        )
    }
}

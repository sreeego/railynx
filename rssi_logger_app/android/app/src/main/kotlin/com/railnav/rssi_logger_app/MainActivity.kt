package com.railnav.rssi_logger_app

import android.os.Build
import android.telephony.SmsManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        private const val SMS_CHANNEL = "railynx/sms"
        private const val SMS_EVENT_CHANNEL = "railynx/sms_replies"

        private const val PREFS = "railynx_sms"
        private const val KEY_WAITING = "waiting_for_reply"
        private const val KEY_PENDING = "pending_reply"

        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        fun emitSmsReply(
            context: Context,
            reply: String
        ) {
            val cleaned = reply.trim()

            if (cleaned.isEmpty()) {
                return
            }

            val prefs = context.getSharedPreferences(
                PREFS,
                Context.MODE_PRIVATE
            )

            prefs.edit()
                .putBoolean(KEY_WAITING, false)
                .putString(KEY_PENDING, cleaned)
                .apply()

            Handler(Looper.getMainLooper()).post {
                eventSink?.success(cleaned)
            }
        }
    }

    override fun configureFlutterEngine(
        flutterEngine: FlutterEngine
    ) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SMS_CHANNEL
        ).setMethodCallHandler { call, result ->

            when (call.method) {

                "sendSms" -> {
                    val phone =
                        call.argument<String>("phone")

                    val message =
                        call.argument<String>("message")

                    if (
                        phone.isNullOrBlank() ||
                        message.isNullOrBlank()
                    ) {
                        result.error(
                            "INVALID_ARGUMENTS",
                            "Phone and message are required.",
                            null
                        )
                        return@setMethodCallHandler
                    }

                    try {
                        val prefs =
                            getSharedPreferences(
                                PREFS,
                                MODE_PRIVATE
                            )

                        // Set this BEFORE sending the SMS so that
                        // an extremely fast 139 reply cannot race us.
                        prefs.edit()
                            .putBoolean(
                                KEY_WAITING,
                                true
                            )
                            .remove(KEY_PENDING)
                            .apply()

                        val smsManager =
                            if (
                                Build.VERSION.SDK_INT >=
                                Build.VERSION_CODES.S
                            ) {
                                getSystemService(
                                    SmsManager::class.java
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                SmsManager.getDefault()
                            }

                        smsManager.sendTextMessage(
                            phone,
                            null,
                            message,
                            null,
                            null
                        )

                        result.success(true)

                    } catch (e: Exception) {

                        getSharedPreferences(
                            PREFS,
                            MODE_PRIVATE
                        )
                            .edit()
                            .putBoolean(
                                KEY_WAITING,
                                false
                            )
                            .apply()

                        result.error(
                            "SMS_FAILED",
                            e.message ?: "SMS failed.",
                            null
                        )
                    }
                }

                "getPendingSmsReply" -> {
                    val prefs =
                        getSharedPreferences(
                            PREFS,
                            MODE_PRIVATE
                        )

                    val pending =
                        prefs.getString(
                            KEY_PENDING,
                            null
                        )

                    if (!pending.isNullOrBlank()) {
                        prefs.edit()
                            .remove(KEY_PENDING)
                            .putBoolean(
                                KEY_WAITING,
                                false
                            )
                            .apply()
                    }

                    result.success(pending)
                }

                else -> {
                    result.notImplemented()
                }
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SMS_EVENT_CHANNEL
        ).setStreamHandler(
            object : EventChannel.StreamHandler {

                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink?
                ) {
                    eventSink = events

                    val prefs =
                        getSharedPreferences(
                            PREFS,
                            MODE_PRIVATE
                        )

                    val pending =
                        prefs.getString(
                            KEY_PENDING,
                            null
                        )

                    if (!pending.isNullOrBlank()) {
                        events?.success(pending)

                        prefs.edit()
                            .remove(KEY_PENDING)
                            .putBoolean(
                                KEY_WAITING,
                                false
                            )
                            .apply()
                    }
                }

                override fun onCancel(
                    arguments: Any?
                ) {
                    eventSink = null
                }
            }
        )
    }
}

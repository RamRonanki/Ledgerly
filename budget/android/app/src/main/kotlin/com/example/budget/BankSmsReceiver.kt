package com.budget.tracker_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Telephony
import org.json.JSONObject

/**
 * Shows a notification when a bank transaction SMS arrives, so it can be
 * categorised and added with one tap. Parsing and categorising happen in
 * the app (Import from SMS); this only decides whether to notify.
 */
class BankSmsReceiver : BroadcastReceiver() {
    companion object {
        const val CHANNEL_ID = "bank_sms"
        const val EXTRA_OPEN_SMS_IMPORT = "openSmsImport"
        private val amount = Regex("(?i)(rs\\.?|inr|₹)\\s*([\\d,]+(?:\\.\\d{1,2})?)")
        private val moneyMoved = Regex("(?i)\\b(debited|credited|spent|sent|received|deposited|withdrawn|paid|txn)\\b")
        private val notMoney = Regex("(?i)\\b(otp|one time password|declined|failed|will be (?:debited|charged)|is due|due on|statement|mandate|offer|smartemi|emi options)\\b")
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        var filter = "HDFC"
        var enabled = true
        try {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            prefs.getString("flutter.userSettings", null)?.let {
                val settings = JSONObject(it)
                filter = settings.optString("smsSenderFilter", "HDFC").ifBlank { "HDFC" }
                enabled = settings.optBoolean("smsNotify", true)
            }
        } catch (_: Exception) {
        }
        if (!enabled) return

        val messages = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
        val bySender = messages.groupBy { it.originatingAddress ?: "" }
        for ((sender, parts) in bySender) {
            val senders = filter.split(",").map { it.trim() }.filter { it.isNotEmpty() }
            if (senders.none { sender.contains(it, ignoreCase = true) }) continue
            val body = parts.joinToString("") { it.messageBody ?: "" }
            if (notMoney.containsMatchIn(body) || !moneyMoved.containsMatchIn(body)) continue
            val value = amount.find(body)?.groupValues?.get(2) ?: continue
            notify(context, "₹$value", body)
        }
    }

    private fun notify(context: Context, value: String, body: String) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Bank transactions", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        val open = Intent(context, MainActivity::class.java).apply {
            putExtra(EXTRA_OPEN_SMS_IMPORT, true)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pending = PendingIntent.getActivity(
            context, 7001, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(context)
        }
        val notification = builder
            .setSmallIcon(R.drawable.notification_icon_android2)
            .setContentTitle("New transaction $value: tap to categorise")
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()
        manager.notify(7001, notification)
    }
}

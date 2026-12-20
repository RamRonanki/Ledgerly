package com.budget.tracker_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Telephony
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private val smsPermissionRequest = 4242
    private var smsChannel: MethodChannel? = null
    private var openSmsImportOnLaunch = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(BankSmsReceiver.EXTRA_OPEN_SMS_IMPORT, false)) {
            smsChannel?.invokeMethod("openSmsImport", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        openSmsImportOnLaunch =
            intent?.getBooleanExtra(BankSmsReceiver.EXTRA_OPEN_SMS_IMPORT, false) == true
        smsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cashew/sms")
        smsChannel!!
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeLaunchAction" -> {
                        result.success(if (openSmsImportOnLaunch) "smsImport" else null)
                        openSmsImportOnLaunch = false
                    }
                    "hasPermission" -> result.success(hasSmsPermission())
                    "canReadSms" -> result.success(
                        checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED
                    )
                    "requestPermission" -> {
                        if (hasSmsPermission()) {
                            result.success(true)
                        } else {
                            pendingPermission?.success(false)
                            pendingPermission = result
                            requestPermissions(
                                arrayOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS),
                                smsPermissionRequest,
                            )
                        }
                    }
                    "readInbox" -> {
                        val limit = call.argument<Int>("limit") ?: 60
                        val senderContains = call.argument<String>("senderContains") ?: ""
                        Thread {
                            try {
                                val rows = readInbox(limit, senderContains)
                                runOnUiThread { result.success(rows) }
                            } catch (e: SecurityException) {
                                runOnUiThread { result.error("PERMISSION_DENIED", "READ_SMS not granted", null) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("READ_FAILED", e.message, null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasSmsPermission() =
        checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED &&
            checkSelfPermission(Manifest.permission.RECEIVE_SMS) == PackageManager.PERMISSION_GRANTED

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == smsPermissionRequest) {
            pendingPermission?.success(
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
            pendingPermission = null
        }
    }

    /** Newest first. Only messages whose sender contains [senderContains]. */
    private fun readInbox(limit: Int, senderContains: String): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        // "HDFC, ICICI" -> either sender
        val senders = senderContains.split(",").map { it.trim() }.filter { it.isNotEmpty() }
            .ifEmpty { listOf("HDFC") }
        contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
            senders.joinToString(" OR ") { "${Telephony.Sms.ADDRESS} LIKE ?" },
            senders.map { "%$it%" }.toTypedArray(),
            "${Telephony.Sms.DATE} DESC",
        )?.use { c ->
            val id = c.getColumnIndexOrThrow(Telephony.Sms._ID)
            val address = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
            val body = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
            val date = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
            while (c.moveToNext() && out.size < limit) {
                out.add(
                    mapOf(
                        "id" to c.getLong(id).toString(),
                        "sender" to (c.getString(address) ?: ""),
                        "body" to (c.getString(body) ?: ""),
                        "date" to c.getLong(date),
                    )
                )
            }
        }
        return out
    }
}
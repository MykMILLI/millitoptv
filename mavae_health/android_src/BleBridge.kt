package __PACKAGE__

// The phone's own Bluetooth for Home Hub pages in the app. Android's WebView has no Web Bluetooth,
// so Home Hub's static/js/mavae_ble.js gives the page `navigator.bluetooth` and sends each step here:
// scan (the app shows a picker), connect, find a service / characteristic, notifications, read and
// write. That's all the treadmill (static/js/ifit_ble.js) and heart-rate straps need, so they run
// exactly as they do in Chrome. GATT steps run one at a time per device, as Android requires.

import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import java.util.UUID

@SuppressLint("MissingPermission")   // the app asks for Bluetooth permission before any of this runs
class BleBridge(private val act: Activity, private val emit: (String, Map<String, Any?>) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val cccd: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    private var scan: ScanCallback? = null
    private val conns = HashMap<String, Conn>()
    var onCountChanged: (Int) -> Unit = {}

    private fun ok(extra: Map<String, Any?> = emptyMap()) = mapOf("ok" to true) + extra
    private fun fail(message: String, error: String = "NetworkError") = mapOf("ok" to false, "message" to message, "error" to error)
    private fun adapter() = (act.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    // ---------------------------------------------------------------- scanning (the app's picker shows what's found)
    fun startScan(filters: List<*>, acceptAll: Boolean): Map<String, Any?> {
        val a = adapter() ?: return fail("This phone has no Bluetooth.", "NotFoundError")
        if (!a.isEnabled) return fail("Turn on Bluetooth, then try again.", "NotFoundError")
        val scanner = a.bluetoothLeScanner ?: return fail("Bluetooth scanning isn't available.", "NotFoundError")
        stopScan()
        val services = HashSet<String>(); val prefixes = ArrayList<String>(); val names = HashSet<String>()
        filters.forEach { f ->
            val m = f as? Map<*, *> ?: return@forEach
            (m["services"] as? List<*>)?.forEach { services += "$it".lowercase() }
            (m["namePrefix"] as? String)?.takeIf { it.isNotEmpty() }?.let { prefixes += it }
            (m["name"] as? String)?.takeIf { it.isNotEmpty() }?.let { names += it }
        }
        val cb = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, r: ScanResult) {
                val name = r.scanRecord?.deviceName ?: try { r.device.name } catch (_: SecurityException) { null } ?: ""
                val uuids = r.scanRecord?.serviceUuids?.map { it.uuid.toString().lowercase() } ?: emptyList()
                if (acceptAll || uuids.any { it in services } || prefixes.any { name.startsWith(it) } || name in names) {
                    main.post { emit("ble_found", mapOf("id" to r.device.address, "name" to name, "rssi" to r.rssi)) }
                }
            }
        }
        scan = cb
        return try {
            scanner.startScan(null, ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), cb)
            main.postDelayed({ if (scan === cb) stopScan() }, 45000)
            ok()
        } catch (e: Exception) { scan = null; fail("Bluetooth scan didn't start: ${e.message}", "NotFoundError") }
    }

    fun stopScan() {
        val cb = scan ?: return
        scan = null
        try { adapter()?.bluetoothLeScanner?.stopScan(cb) } catch (_: Exception) {}
    }

    // ---------------------------------------------------------------- connections
    private inner class Conn(val address: String) {
        var gatt: BluetoothGatt? = null
        var ready: ((Map<String, Any?>) -> Unit)? = null
        val ops = ArrayDeque<Pair<(BluetoothGatt) -> Boolean, (Map<String, Any?>) -> Unit>>()
        var busy: ((Map<String, Any?>) -> Unit)? = null
        var token = 0

        fun enqueue(start: (BluetoothGatt) -> Boolean, done: (Map<String, Any?>) -> Unit) { main.post { ops.addLast(start to done); next() } }

        fun next() {
            if (busy != null) return
            val g = gatt ?: run { while (ops.isNotEmpty()) ops.removeFirst().second(fail("Not connected.")); return }
            val (start, done) = ops.removeFirstOrNull() ?: return
            busy = done
            val mine = ++token
            val started = try { start(g) } catch (e: Exception) { false }
            if (!started) { finish(fail("Bluetooth said no to that step.")); return }
            main.postDelayed({ if (token == mine && busy != null) finish(fail("The device didn't answer in time.")) }, 6000)
        }

        fun finish(result: Map<String, Any?>) {
            main.post {
                val d = busy ?: return@post
                busy = null
                d(result)
                next()
            }
        }

        fun lost() {
            main.post {
                val r = ready; ready = null
                r?.invoke(fail("Couldn't connect to it. Make sure it's on and close by."))
                busy?.invoke(fail("Disconnected.")); busy = null
                while (ops.isNotEmpty()) ops.removeFirst().second(fail("Disconnected."))
                try { gatt?.close() } catch (_: Exception) {}
                gatt = null
                if (conns[address] === this) { conns.remove(address); onCountChanged(conns.size) }
                if (r == null) emit("ble_event", mapOf("type" to "disconnected", "id" to address))
            }
        }

        val callback = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                if (newState == BluetoothProfile.STATE_CONNECTED) main.post { try { g.discoverServices() } catch (_: Exception) { lost() } }
                else if (newState == BluetoothProfile.STATE_DISCONNECTED) lost()
            }

            override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
                main.post {
                    val r = ready; ready = null
                    if (status == BluetoothGatt.GATT_SUCCESS) { onCountChanged(conns.size); r?.invoke(ok()) }
                    else { r?.invoke(fail("Couldn't read the device's services.")); try { g.disconnect() } catch (_: Exception) {} }
                }
            }

            override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) =
                finish(if (status == BluetoothGatt.GATT_SUCCESS) ok() else fail("Write failed ($status)."))

            override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) =
                finish(if (status == BluetoothGatt.GATT_SUCCESS) ok() else fail("Couldn't turn on notifications ($status)."))

            override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int) =
                finish(if (status == BluetoothGatt.GATT_SUCCESS) ok(mapOf("data" to b64(value))) else fail("Read failed ($status)."))

            @Deprecated("Android 12 and older")
            @Suppress("DEPRECATION")
            override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
                if (Build.VERSION.SDK_INT < 33) finish(if (status == BluetoothGatt.GATT_SUCCESS) ok(mapOf("data" to b64(c.value ?: ByteArray(0)))) else fail("Read failed ($status)."))
            }

            override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) = changed(c, value)

            @Deprecated("Android 12 and older")
            @Suppress("DEPRECATION")
            override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
                if (Build.VERSION.SDK_INT < 33) changed(c, c.value ?: ByteArray(0))
            }

            private fun changed(c: BluetoothGattCharacteristic, value: ByteArray) {
                val ev = mapOf("type" to "value", "id" to address, "service" to c.service.uuid.toString().lowercase(),
                    "char" to c.uuid.toString().lowercase(), "data" to b64(value))
                main.post { emit("ble_event", ev) }
            }
        }
    }

    private fun b64(b: ByteArray) = Base64.encodeToString(b, Base64.NO_WRAP)

    fun connect(address: String, done: (Map<String, Any?>) -> Unit) {
        stopScan()
        val a = adapter() ?: return done(fail("This phone has no Bluetooth."))
        val dev: BluetoothDevice = try { a.getRemoteDevice(address) } catch (_: Exception) { return done(fail("That device isn't known.", "NotFoundError")) }
        conns.remove(address)?.let { old -> try { old.gatt?.close() } catch (_: Exception) {} }
        val c = Conn(address)
        conns[address] = c
        c.ready = done
        c.gatt = dev.connectGatt(act, false, c.callback, BluetoothDevice.TRANSPORT_LE)
        main.postDelayed({ if (c.ready != null) { try { c.gatt?.disconnect() } catch (_: Exception) {}; c.lost() } }, 20000)
    }

    fun disconnect(address: String): Map<String, Any?> {
        val c = conns[address] ?: return ok()
        try { c.gatt?.disconnect() } catch (_: Exception) {}
        main.postDelayed({ if (conns[address] === c) c.lost() }, 1500)    // some devices never confirm
        return ok()
    }

    fun disconnectAll() { conns.keys.toList().forEach { disconnect(it) } }

    private fun find(address: String, service: String, char: String? = null): Triple<Conn?, Any?, String?> {
        val c = conns[address] ?: return Triple(null, null, "Not connected.")
        val g = c.gatt ?: return Triple(null, null, "Not connected.")
        val s = try { g.getService(UUID.fromString(service)) } catch (_: Exception) { null } ?: return Triple(c, null, "No service $service on this device.")
        if (char == null) return Triple(c, s, null)
        val ch = try { s.getCharacteristic(UUID.fromString(char)) } catch (_: Exception) { null } ?: return Triple(c, null, "No characteristic $char on this device.")
        return Triple(c, ch, null)
    }

    fun service(address: String, service: String): Map<String, Any?> =
        find(address, service).third?.let { fail(it, "NotFoundError") } ?: ok()

    fun characteristic(address: String, service: String, char: String): Map<String, Any?> {
        val (_, ch, err) = find(address, service, char)
        if (err != null) return fail(err, "NotFoundError")
        val p = (ch as BluetoothGattCharacteristic).properties
        return ok(mapOf("properties" to mapOf(
            "read" to (p and BluetoothGattCharacteristic.PROPERTY_READ != 0),
            "write" to (p and BluetoothGattCharacteristic.PROPERTY_WRITE != 0),
            "writeWithoutResponse" to (p and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0),
            "notify" to (p and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0),
            "indicate" to (p and BluetoothGattCharacteristic.PROPERTY_INDICATE != 0))))
    }

    @Suppress("DEPRECATION")
    fun subscribe(address: String, service: String, char: String, on: Boolean, done: (Map<String, Any?>) -> Unit) {
        val (c, chAny, err) = find(address, service, char)
        if (err != null || c == null) return done(fail(err ?: "Not connected.", "NotFoundError"))
        val ch = chAny as BluetoothGattCharacteristic
        c.enqueue({ g ->
            g.setCharacteristicNotification(ch, on)
            val d = ch.getDescriptor(cccd)
            if (d == null) { c.finish(ok()); true }
            else {
                val v = when {
                    !on -> BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
                    ch.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY == 0 -> BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
                    else -> BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                }
                if (Build.VERSION.SDK_INT >= 33) g.writeDescriptor(d, v) == BluetoothGatt.GATT_SUCCESS
                else { d.value = v; g.writeDescriptor(d) }
            }
        }, done)
    }

    @Suppress("DEPRECATION")
    fun write(address: String, service: String, char: String, data: String, response: Boolean, done: (Map<String, Any?>) -> Unit) {
        val (c, chAny, err) = find(address, service, char)
        if (err != null || c == null) return done(fail(err ?: "Not connected.", "NotFoundError"))
        val ch = chAny as BluetoothGattCharacteristic
        val bytes = try { Base64.decode(data, Base64.DEFAULT) } catch (_: Exception) { return done(fail("Bad data.")) }
        val type = if (response) BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT else BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        c.enqueue({ g ->
            if (Build.VERSION.SDK_INT >= 33) g.writeCharacteristic(ch, bytes, type) == BluetoothGatt.GATT_SUCCESS
            else { ch.writeType = type; ch.value = bytes; g.writeCharacteristic(ch) }
        }, done)
    }

    fun read(address: String, service: String, char: String, done: (Map<String, Any?>) -> Unit) {
        val (c, chAny, err) = find(address, service, char)
        if (err != null || c == null) return done(fail(err ?: "Not connected.", "NotFoundError"))
        val ch = chAny as BluetoothGattCharacteristic
        c.enqueue({ g -> g.readCharacteristic(ch) }, done)
    }
}

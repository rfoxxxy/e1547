package e1547.api

import platform.Foundation.NSRecursiveLock

internal actual fun createDeliveryGate(): DeliveryGate = AppleDeliveryGate()

private class AppleDeliveryGate : DeliveryGate {
    private val lock = NSRecursiveLock()
    private var closed = false
    override val isClosed: Boolean get() = locked { closed }
    override fun deliver(action: () -> Unit) = locked { if (!closed) action() }
    override fun close() = locked { closed = true }

    private inline fun <T> locked(action: () -> T): T {
        lock.lock()
        return try { action() } finally { lock.unlock() }
    }
}

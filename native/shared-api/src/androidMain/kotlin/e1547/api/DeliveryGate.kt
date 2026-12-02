package e1547.api

internal actual fun createDeliveryGate(): DeliveryGate = AndroidDeliveryGate()

private class AndroidDeliveryGate : DeliveryGate {
    private val lock = Any()
    private var closed = false
    override val isClosed: Boolean get() = synchronized(lock) { closed }
    override fun deliver(action: () -> Unit) = synchronized(lock) { if (!closed) action() }
    override fun close() = synchronized(lock) { closed = true }
}

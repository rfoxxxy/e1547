package e1547.api

/** Serializes callback publication with disposal, including reentrant close from a callback. */
internal interface DeliveryGate {
    val isClosed: Boolean
    fun deliver(action: () -> Unit)
    fun close()
}

internal expect fun createDeliveryGate(): DeliveryGate

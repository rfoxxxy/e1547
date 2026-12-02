package cc.neonteam.e1547.core.selection

/** Only the currently available IDs participate; hidden/other-scope selections are untouched. */
fun <T> allAvailableSelected(available: Collection<T>, selected: Collection<T>): Boolean =
    available.isNotEmpty() && selected.toSet().containsAll(available)

fun <T> toggleAvailableSelection(available: Collection<T>, selected: Collection<T>): Set<T> {
    val scope = available.toSet()
    val current = selected.toSet()
    return if (scope.isNotEmpty() && current.containsAll(scope)) current - scope else current + scope
}

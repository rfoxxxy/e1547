package cc.neonteam.e1547.feature.markup

import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.BaselineShift
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import cc.neonteam.e1547.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val LocalDTextThumbnail = compositionLocalOf<(@Composable (DTextThumbnailReference) -> Unit)?> { null }

/**
 * Embeddable native reader: its parent owns vertical scrolling. The optional
 * thumbnail slot receives visible refs only; the caller must apply account,
 * blacklist and deleted rules before fetching/rendering any media.
 */
@Composable
fun DTextView(text: String, onOpenLink: (String) -> Unit, modifier: Modifier = Modifier,
              thumbnailContent: (@Composable (DTextThumbnailReference) -> Unit)? = null) {
    val parsed by produceState<Pair<String, DTextDocument>?>(null, text) {
        val source = text
        value = null
        val document = withContext(Dispatchers.Default) {
            val context = coroutineContext
            DTextParser.parse(source) { !context.isActive }
        }
        if (document != null) value = source to document
    }
    val document = parsed?.takeIf { it.first == text }?.second
    if (document == null) {
        if (text.isNotEmpty()) Text(stringResource(R.string.markup_loading), modifier = modifier, style = MaterialTheme.typography.bodyMedium)
        return
    }
    var revealed by remember(document) { mutableStateOf(emptySet<String>()) }
    var expanded by remember(document) { mutableStateOf(initialExpanded(document.children)) }
    val targets = remember(document) { mutableMapOf<String, BringIntoViewRequester>() }
    val anchorPaths = remember(document) { anchorPaths(document.children) }
    val scope = rememberCoroutineScope()
    val currentOpenLink by rememberUpdatedState(onOpenLink)
    val open: (String) -> Unit = { href ->
        val name = if (href.startsWith("#")) normalizeAnchor(Uri.decode(href.substring(1))) else null
        val path = name?.let(anchorPaths::get)
        if (name != null && path != null) {
            expanded = expanded + path
            scope.launch {
                withFrameNanos { }
                targets[name]?.bringIntoView()
            }
        } else currentOpenLink(href)
    }
    CompositionLocalProvider(LocalDTextThumbnail provides thumbnailContent) {
    SelectionContainer(modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            document.children.forEachIndexed { index, node ->
                key(index) {
                    DTextBlock(node, "$index", revealed, { item -> revealed = if (item in revealed) revealed - item else revealed + item },
                        expanded, { item -> expanded = if (item in expanded) expanded - item else expanded + item }, targets, open)
                }
            }
        }
    }
    }
}

@Composable
private fun DTextBlock(node: DTextNode, path: String, revealed: Set<String>, toggleSpoiler: (String) -> Unit,
                       expanded: Set<String>, toggleBlock: (String) -> Unit,
                       targets: MutableMap<String, BringIntoViewRequester>, openLink: (String) -> Unit) {
    val requester = remember(path) { BringIntoViewRequester() }
    val names = remember(node) { inlineAnchors(node) }
    DisposableEffect(names, requester) {
        names.forEach { targets[normalizeAnchor(it)] = requester }
        onDispose { names.forEach { if (targets[normalizeAnchor(it)] === requester) targets.remove(normalizeAnchor(it)) } }
    }
    Column(Modifier.fillMaxWidth().bringIntoViewRequester(requester)) {
        when (node.type) {
            "paragraph", "literal_html" -> DTextInline(node.children, path, revealed, toggleSpoiler, openLink, prefix = node.attributes["prefix"].orEmpty())
            "header" -> DTextInline(node.children, path, revealed, toggleSpoiler, openLink,
                modifier = Modifier.semantics { heading() }, style = when (node.numbers["level"]) {
                    1 -> MaterialTheme.typography.headlineLarge
                    2 -> MaterialTheme.typography.headlineMedium
                    3 -> MaterialTheme.typography.headlineSmall
                    else -> MaterialTheme.typography.titleMedium
                })
            "quote" -> Row(Modifier.height(IntrinsicSize.Min)) {
                Box(Modifier.width(3.dp).fillMaxHeight().background(DTextColors.resolve(node.attributes["color"]) ?: MaterialTheme.colorScheme.outline))
                Column(Modifier.padding(start = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    node.children.forEachIndexed { index, child -> DTextBlock(child, "$path/$index", revealed, toggleSpoiler, expanded, toggleBlock, targets, openLink) }
                }
            }
            "spoiler_block", "section" -> {
                val disclosureState = stringResource(if (path in expanded) R.string.markup_expanded else R.string.markup_collapsed)
                // The disclosure label is a control, not selectable document
                // text. Otherwise a second tap can start word selection.
                DisableSelection {
                    TextButton(onClick = { toggleBlock(path) }, modifier = Modifier.fillMaxWidth().semantics { stateDescription = disclosureState }) {
                        Text(node.attributes["title"] ?: stringResource(if (node.type == "section") R.string.markup_section else R.string.markup_spoiler), modifier = Modifier.weight(1f))
                        Text(if (path in expanded) "−" else "+", Modifier.clearAndSetSemantics {})
                    }
                }
                if (path in expanded) {
                    Column(Modifier.padding(start = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        node.children.forEachIndexed { index, child -> DTextBlock(child, "$path/$index", revealed, toggleSpoiler, expanded, toggleBlock, targets, openLink) }
                    }
                }
            }
            "code_block", "raw_block_text" -> Text(node.content,
                modifier = Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).horizontalScroll(rememberScrollState()).padding(10.dp),
                fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
            "list" -> Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                node.collections["items"].orEmpty().forEachIndexed { index, item ->
                    Row(Modifier.padding(start = (maxOf(0, (item.numbers["depth"] ?: 1) - 1) * 16).dp)) {
                        Text("•", Modifier.padding(end = 8.dp))
                        DTextInline(item.children, "$path/item$index", revealed, toggleSpoiler, openLink)
                    }
                }
            }
            "table", "ltable" -> Column(Modifier.horizontalScroll(rememberScrollState())) {
                tableRows(node).forEachIndexed { row, item ->
                    Row(Modifier.height(IntrinsicSize.Min)) {
                        item.collections["cells"].orEmpty().forEachIndexed { column, cell ->
                            DTextInline(cell.children, "$path/row$row/cell$column", revealed, toggleSpoiler, openLink,
                                modifier = Modifier.width(180.dp).fillMaxHeight().border(0.5.dp, MaterialTheme.colorScheme.outlineVariant).padding(8.dp),
                                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = if (cell.attributes["cellType"] == "th") FontWeight.SemiBold else FontWeight.Normal))
                        }
                    }
                }
            }
            else -> DTextInline(node.children, path, revealed, toggleSpoiler, openLink)
        }
    }
}

@Composable
private fun DTextInline(nodes: List<DTextNode>, path: String, revealed: Set<String>, toggleSpoiler: (String) -> Unit,
                        openLink: (String) -> Unit, modifier: Modifier = Modifier,
                        style: TextStyle = MaterialTheme.typography.bodyMedium, prefix: String = "") {
    val primary = MaterialTheme.colorScheme.primary
    val background = MaterialTheme.colorScheme.surfaceContainerHighest
    val spoilerLabel = stringResource(R.string.markup_spoiler_show)
    val open by rememberUpdatedState(openLink)
    val toggle by rememberUpdatedState(toggleSpoiler)
    val formatted = remember(nodes, path, revealed, primary, background, spoilerLabel, prefix) {
        buildAnnotatedString {
            append(prefix)
            appendDText(nodes, path, revealed, primary, background, spoilerLabel, { open(it) }, { toggle(it) })
        }
    }
    val thumbnail = LocalDTextThumbnail.current
    val references = remember(nodes, path, revealed) { visibleDTextThumbnails(nodes, path, revealed) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(formatted, style = style)
        if (thumbnail != null && references.isNotEmpty()) {
            DisableSelection {
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    references.forEachIndexed { index, reference -> key(index) { thumbnail(reference) } }
                }
            }
        }
    }
}

private fun AnnotatedString.Builder.appendDText(nodes: List<DTextNode>, path: String, revealed: Set<String>, linkColor: Color,
                                               background: Color, spoilerLabel: String, open: (String) -> Unit,
                                               toggle: (String) -> Unit, linksEnabled: Boolean = true) {
    nodes.forEachIndexed { index, node ->
        val key = "$path/inline$index"
        val children: AnnotatedString.Builder.() -> Unit = {
            appendDText(node.children, key, revealed, linkColor, background, spoilerLabel, open, toggle, linksEnabled)
        }
        when (node.type) {
            "text" -> append(node.content)
            "line_break" -> append('\n')
            "internal_anchor" -> Unit
            "bold" -> withStyle(SpanStyle(fontWeight = FontWeight.Bold), children)
            "italic" -> withStyle(SpanStyle(fontStyle = FontStyle.Italic), children)
            "underline" -> withStyle(SpanStyle(textDecoration = TextDecoration.Underline), children)
            "strikeout" -> withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough), children)
            "superscript" -> withStyle(SpanStyle(baselineShift = BaselineShift.Superscript, fontSize = 0.8.em), children)
            "subscript" -> withStyle(SpanStyle(baselineShift = BaselineShift.Subscript, fontSize = 0.8.em), children)
            "inline_code" -> withStyle(SpanStyle(fontFamily = FontFamily.Monospace, background = background)) { append(node.content) }
            "color" -> withStyle(SpanStyle(color = DTextColors.resolve(node.attributes["color"]) ?: Color.Unspecified), children)
            "link" -> {
                val href = node.attributes["href"]
                if (href != null && linksEnabled) withLink(LinkAnnotation.Url(href, TextLinkStyles(SpanStyle(color = linkColor))) { open(href) }, children)
                else children()
            }
            "inline_spoiler" -> withLink(LinkAnnotation.Clickable(key, TextLinkStyles(SpanStyle(color = linkColor, background = background))) { toggle(key) }) {
                if (key in revealed) appendDText(node.children, key, revealed, linkColor, background, spoilerLabel, open, toggle, linksEnabled = false)
                else append(spoilerLabel)
            }
            else -> children()
        }
    }
}
private fun tableRows(node: DTextNode): List<DTextNode> = if (node.type == "table_row") listOf(node)
    else (node.collections["rows"] ?: node.children).flatMap(::tableRows)
private fun normalizeAnchor(value: String) = value.lowercase().replace(' ', '_')
private fun inlineAnchors(node: DTextNode): List<String> {
    if (node.type == "internal_anchor") return listOfNotNull(node.attributes["name"])
    return node.collections.values.flatten().filter { it.type !in setOf("paragraph", "header", "quote", "section", "spoiler_block") }.flatMap(::inlineAnchors)
}
private fun initialExpanded(nodes: List<DTextNode>, prefix: String = ""): Set<String> = buildSet {
    nodes.forEachIndexed { index, node ->
        val path = if (prefix.isEmpty()) "$index" else "$prefix/$index"
        if (node.flags["expanded"] == true) add(path)
        addAll(initialExpanded(node.children, path))
    }
}
private fun anchorPaths(nodes: List<DTextNode>, prefix: String = "", ancestors: List<String> = emptyList()): Map<String, List<String>> = buildMap {
    nodes.forEachIndexed { index, node ->
        val path = if (prefix.isEmpty()) "$index" else "$prefix/$index"
        inlineAnchors(node).forEach { put(normalizeAnchor(it), ancestors) }
        val parent = if (node.type in setOf("section", "spoiler_block")) ancestors + path else ancestors
        putAll(anchorPaths(node.children, path, parent))
    }
}

package cc.neonteam.e1547.feature.privacy

import android.content.Intent
import android.provider.Settings
import android.os.Build
import android.view.inputmethod.EditorInfo
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.TextObfuscationMode
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.InterceptPlatformTextInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.PlatformTextInputInterceptor
import androidx.compose.ui.platform.PlatformTextInputMethodRequest
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.privacy.*
import cc.neonteam.e1547.ui.navigation.FullscreenDialog
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** Keep the original composition alive; the secure native dialog also covers its presented sheets. */
@Composable fun PrivacyHost(controller: PrivacyController, content: @Composable () -> Unit) {
    val state by controller.state.collectAsStateWithLifecycle()
    val blocked = state.loading || state.locked
    val activity = LocalActivity.current
    val focus = LocalFocusManager.current
    LaunchedEffect(controller) { controller.initialize() }
    LaunchedEffect(blocked) { if (blocked) focus.clearFocus(force = true) }
    DisposableEffect(controller, activity) { onDispose { controller.cancelAuthentication() } }
    IncognitoKeyboardHost(state.incognitoKeyboard) {
        Box(Modifier.fillMaxSize()) {
            // Modifier changes preserve the subtree and its ViewModel/text/scroll state.
            Box(Modifier.fillMaxSize().drawWithContent { if (!blocked) drawContent() }
                .then(if (blocked) Modifier.clearAndSetSemantics {} else Modifier)
                .onPreviewKeyEvent { blocked }
                .pointerInput(blocked) {
                    if (blocked) awaitPointerEventScope {
                        while (true) awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() }
                    }
                }) { content() }
        }
    }
    if (blocked) FullscreenDialog(onDismissRequest = {},
        dismissOnBackPress = false, dismissOnClickOutside = false, securePolicy = SecureFlagPolicy.SecureOn,
    ) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            IncognitoKeyboardHost(true) { PrivacyGate(controller, state) }
        }
    }
}

/** State-based Compose input keeps its normal connection; only the IME privacy flag changes. */
@OptIn(ExperimentalComposeUiApi::class)
@Composable fun IncognitoKeyboardHost(enabled: Boolean, content: @Composable () -> Unit) {
    val interceptor = remember(enabled) {
        PlatformTextInputInterceptor { request, next ->
            next.startInputMethod(PlatformTextInputMethodRequest { attributes ->
                request.createInputConnection(attributes).also {
                    if (enabled) attributes.imeOptions = attributes.imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
                }
            })
        }
    }
    InterceptPlatformTextInput(interceptor = interceptor, content = content)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun PrivacyGate(controller: PrivacyController, state: PrivacyState) {
    // Do not use rememberSaveable/rememberTextFieldState for secrets: those save
    // their content into Activity state. These buffers live only in this screen.
    val pin = remember { TextFieldState() }
    val requester = remember { FocusRequester() }
    val activity = LocalActivity.current
    val context = LocalContext.current
    val reason = stringResource(R.string.privacy_authentication_reason)
    var settingsFailed by remember { mutableStateOf(false) }
    BackHandler { }
    DisposableEffect(pin) { onDispose { pin.clear() } }
    LaunchedEffect(state.cycle) { pin.clear(); settingsFailed = false }
    LaunchedEffect(state.cycle, state.loading, state.biometricEnabled, state.biometricAvailable, activity) {
        if (!state.loading && state.storageLoaded && state.biometricEnabled && state.biometricAvailable) controller.unlockWithBiometrics(activity, reason)
        else if (!state.loading && state.storageLoaded && state.hasPin && !state.biometricEnabled) { withFrameNanos { }; requester.requestFocus() }
    }
    fun unlock() { val value = pin.text.toString(); pin.clear(); controller.unlock(value) }
    Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.size(96.dp))
        Spacer(Modifier.height(24.dp))
        Text(stringResource(R.string.privacy_locked), style = MaterialTheme.typography.headlineMedium, textAlign = TextAlign.Center)
        Spacer(Modifier.height(20.dp))
        if (state.loading) CircularProgressIndicator()
        else if (!state.storageLoaded) {
            Text(stringResource(R.string.privacy_storage_failed), textAlign = TextAlign.Center)
            Spacer(Modifier.height(16.dp))
            Button(onClick = controller::initialize, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text(stringResource(R.string.action_retry)) }
        } else {
            if (state.hasPin) {
                OutlinedSecureTextField(state = pin, label = { Text(stringResource(R.string.privacy_pin)) },
                    textObfuscationMode = TextObfuscationMode.Hidden, enabled = !state.authenticating,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
                    onKeyboardAction = { unlock() }, modifier = Modifier.fillMaxWidth().focusRequester(requester))
                Spacer(Modifier.height(16.dp))
                Button(onClick = ::unlock, enabled = pin.text.isNotEmpty() && !state.authenticating,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp), shape = MaterialTheme.shapes.extraLarge) {
                    Text(stringResource(R.string.privacy_unlock), style = MaterialTheme.typography.titleMedium)
                }
            }
            if (state.biometricEnabled) {
                Spacer(Modifier.height(12.dp))
                FilledTonalButton(onClick = { controller.unlockWithBiometrics(activity, reason) },
                    enabled = state.biometricAvailable && !state.authenticating, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) {
                    Text(stringResource(R.string.privacy_use_device_authentication))
                }
                if (!state.biometricAvailable) {
                    Text(stringResource(R.string.privacy_authentication_unavailable), Modifier.padding(top = 16.dp), textAlign = TextAlign.Center)
                    TextButton(onClick = {
                        runCatching { context.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS)) }.onFailure { settingsFailed = true }
                    }) { Text(stringResource(R.string.privacy_open_security_settings)) }
                }
            }
            if (state.authenticating) CircularProgressIndicator(Modifier.padding(16.dp))
            state.error?.let { Text(privacyError(it), Modifier.padding(top = 12.dp), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center) }
            if (settingsFailed) Text(stringResource(R.string.privacy_settings_unavailable), Modifier.padding(top = 12.dp))
        }
    }
}

@HiltViewModel class PrivacySettingsViewModel @Inject constructor(val controller: PrivacyController) : ViewModel()

/** Settings rows; the parent owns scrolling and navigation. */
@Composable fun PrivacySettings(modifier: Modifier = Modifier) {
    val activity = LocalActivity.current as ComponentActivity
    val model: PrivacySettingsViewModel = viewModel(factory = activity.defaultViewModelProviderFactory)
    val controller = model.controller
    val state by controller.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var setup by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<PrivacyError?>(null) }
    LaunchedEffect(controller) { controller.initialize() }
    LaunchedEffect(state.cycle) { setup = false }
    LaunchedEffect(state.cycle, state.locked) { if (state.locked) setup = false }
    Column(modifier) {
        Text(stringResource(R.string.privacy_title), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        ListItem(content = { Text(stringResource(R.string.privacy_secure_display)) }, supportingContent = { Text(stringResource(R.string.privacy_secure_display_help)) },
            trailingContent = { Switch(state.secureDisplay, controller::secureDisplay, enabled = controller.unlocked) })
        ListItem(content = { Text(stringResource(R.string.privacy_incognito_keyboard)) }, supportingContent = { Text(stringResource(R.string.privacy_incognito_keyboard_help)) },
            trailingContent = { Switch(state.incognitoKeyboard, controller::incognitoKeyboard, enabled = controller.unlocked) })
        ListItem(content = { Text(stringResource(if (state.hasPin) R.string.privacy_change_pin else R.string.privacy_set_pin)) },
            trailingContent = { TextButton(onClick = { error = null; setup = true }, enabled = controller.unlocked && !state.saving) { Text(stringResource(R.string.privacy_edit)) } })
        if (state.hasPin) ListItem(content = { Text(stringResource(R.string.privacy_remove_pin)) }, trailingContent = {
            TextButton(onClick = { scope.launch {
                try { controller.removePin(); error = null } catch (failure: Exception) { if (failure is CancellationException) throw failure; error = (failure as? PrivacyException)?.reason ?: PrivacyError.STORAGE }
            } }, enabled = controller.unlocked && !state.saving) { Text(stringResource(R.string.privacy_remove)) }
        })
        ListItem(content = { Text(stringResource(R.string.privacy_device_authentication)) }, supportingContent = { Text(stringResource(R.string.privacy_lock_help)) },
            trailingContent = { Switch(state.biometricEnabled, { enabled -> scope.launch {
                try { controller.setBiometricEnabled(enabled); error = null } catch (failure: Exception) { if (failure is CancellationException) throw failure; error = (failure as? PrivacyException)?.reason ?: PrivacyError.STORAGE }
            } }, enabled = controller.unlocked && !state.saving && (state.biometricAvailable || state.biometricEnabled)) })
        if (Build.VERSION.SDK_INT < 33) Text(stringResource(R.string.privacy_android32_screenshots), Modifier.padding(16.dp), style = MaterialTheme.typography.bodySmall)
        (error ?: state.error)?.let { Text(privacyError(it), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.error) }
    }
    if (setup) PinSetup(controller, onDismiss = { setup = false })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun PinSetup(controller: PrivacyController, onDismiss: () -> Unit) {
    val pin = remember { TextFieldState() }
    val confirmation = remember { TextFieldState() }
    val scope = rememberCoroutineScope()
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<PrivacyError?>(null) }
    DisposableEffect(pin, confirmation) { onDispose { pin.clear(); confirmation.clear() } }
    Dialog(onDismissRequest = { if (!saving) onDismiss() }, properties = DialogProperties(
        dismissOnBackPress = !saving, dismissOnClickOutside = !saving, securePolicy = SecureFlagPolicy.SecureOn,
    )) {
        Surface(shape = MaterialTheme.shapes.extraLarge) {
            IncognitoKeyboardHost(true) {
                Column(Modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Text(stringResource(R.string.privacy_set_pin), style = MaterialTheme.typography.titleLarge)
                    OutlinedSecureTextField(state = pin, label = { Text(stringResource(R.string.privacy_new_pin)) }, textObfuscationMode = TextObfuscationMode.Hidden,
                        enabled = !saving, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Next), modifier = Modifier.fillMaxWidth())
                    OutlinedSecureTextField(state = confirmation, label = { Text(stringResource(R.string.privacy_confirm_pin)) }, textObfuscationMode = TextObfuscationMode.Hidden,
                        enabled = !saving, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword), modifier = Modifier.fillMaxWidth())
                    error?.let { Text(privacyError(it), color = MaterialTheme.colorScheme.error) }
                    if (saving) LinearProgressIndicator(Modifier.fillMaxWidth())
                    Button(onClick = {
                        saving = true; error = null
                        val value = pin.text.toString(); val repeated = confirmation.text.toString()
                        scope.launch {
                            try { controller.setPin(value, repeated); pin.clear(); confirmation.clear(); onDismiss() }
                            catch (failure: Exception) { if (failure is CancellationException) throw failure; error = (failure as? PrivacyException)?.reason ?: PrivacyError.STORAGE }
                            finally { saving = false }
                        }
                    }, enabled = !saving && pin.text.isNotEmpty() && confirmation.text.isNotEmpty(), modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) {
                        Text(stringResource(R.string.action_save), style = MaterialTheme.typography.titleMedium)
                    }
                    OutlinedButton(onClick = { pin.clear(); confirmation.clear(); onDismiss() }, enabled = !saving,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text(stringResource(R.string.action_cancel)) }
                }
            }
        }
    }
}

private fun TextFieldState.clear() { edit { replace(0, length, "") } }

@Composable private fun privacyError(error: PrivacyError): String = stringResource(when (error) {
    PrivacyError.EMPTY_PIN -> R.string.privacy_pin_empty
    PrivacyError.PIN_MISMATCH -> R.string.privacy_pin_mismatch
    PrivacyError.INCORRECT_PIN -> R.string.privacy_pin_incorrect
    PrivacyError.AUTHENTICATION -> R.string.privacy_authentication_failed
    PrivacyError.CANCELLED -> R.string.privacy_authentication_cancelled
    PrivacyError.UNAVAILABLE -> R.string.privacy_authentication_unavailable
    PrivacyError.STORAGE -> R.string.privacy_storage_failed
    PrivacyError.PREFERENCES -> R.string.privacy_preferences_failed
})

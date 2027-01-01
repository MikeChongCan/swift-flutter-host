package dev.swift_host.trails

import android.os.Bundle
import android.os.Debug
import android.os.Process
import android.os.SystemClock
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class TrailActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        window.decorView.viewTreeObserver.registerFrameCommitCallback {
            val elapsed = SystemClock.uptimeMillis() - Process.getStartUptimeMillis()
            Log.i("Trails", "home flavor=${BuildConfig.FLAVOR} restored=${savedInstanceState != null} startMs=$elapsed")
        }
        setContent {
            MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
                Surface(Modifier.fillMaxSize()) { Outings() }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        sampleMemory("host")
    }
}

// Wait for the transition to finish. Discard samples for screens left early.
internal fun LifecycleOwner.sampleMemory(page: String) = lifecycleScope.launch(Dispatchers.Default) {
    delay(2000)
    val pss = Debug.getPss()
    if (lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)) {
        Log.i("Trails", "page=$page pssKiB=$pss")
    }
}

@Composable
private fun Outings() {
    var detail by rememberSaveable { mutableStateOf(false) }
    var name by rememberSaveable { mutableStateOf<String?>(null) }
    var guests by rememberSaveable { mutableIntStateOf(2) }
    var saved by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val launch = rememberLauncherForActivityResult(EditGroup()) { result ->
        saved = result != null
        if (result != null) {
            name = result.name
            guests = result.guests
        }
        Log.i("Trails", "saved=$saved guests=$guests")
    }
    val group = name ?: stringResource(R.string.default_group)
    BackHandler(detail) { detail = false }
    Column(
        Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        Text(stringResource(if (detail) R.string.walk else R.string.app_name), style = MaterialTheme.typography.headlineLarge)
        ElevatedCard(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(if (detail) R.string.group else R.string.walk), style = MaterialTheme.typography.titleLarge)
                Text(if (detail) stringResource(R.string.summary, group, guests) else stringResource(R.string.schedule))
            }
        }
        if (detail) {
            Button(onClick = { launch.launch(GroupDraft(group, guests)) }, enabled = BuildConfig.FLAVOR == "embedded") {
                Text(stringResource(R.string.edit))
            }
            saved?.let { Text(stringResource(if (it) R.string.saved else R.string.cancelled)) }
            TextButton(onClick = { detail = false }) { Text(stringResource(R.string.back)) }
        } else {
            Button(onClick = { detail = true }) { Text(stringResource(R.string.details)) }
        }
    }
}

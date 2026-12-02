package cc.neonteam.e1547.probe

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import cc.neonteam.e1547.theme.E1547Theme

/** Keeps P0 media acceptance independent from product onboarding and stored accounts. */
class MediaProbeActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { E1547Theme { MediaProbeScreen() } }
    }
}

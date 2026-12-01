// The Compose side of the window's posture (Android/Views/WindowPosture+Android.swift): the
// separating vertical hinge of a half-open foldable, such as a Pixel Fold held like a book,
// which the split tabs' list boundary follows as it follows iOS's division region. A flat
// unfolded screen has no separating hinge, so it reports none.
package piru.module

import androidx.compose.material3.adaptive.currentWindowAdaptiveInfo
import androidx.compose.material3.adaptive.separatingVerticalHingeBounds
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.platform.LocalDensity

/// Reports the hinge to Swift in window dp, once per change rather than per composition.
@Composable
fun ReportWindowPosture() {
    val hinge = currentWindowAdaptiveInfo().windowPosture.separatingVerticalHingeBounds.firstOrNull()
    val density = LocalDensity.current
    LaunchedEffect(hinge, density) {
        if (hinge == null) {
            AndroidWindowPosture.shared.clearFold()
        } else {
            with(density) {
                AndroidWindowPosture.shared.setFold(
                    hinge.left.toDp().value.toDouble(),
                    hinge.top.toDp().value.toDouble(),
                    hinge.width.toDp().value.toDouble(),
                    hinge.height.toDp().value.toDouble(),
                )
            }
        }
    }
}

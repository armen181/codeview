package com.codeview.codeview

import android.graphics.Insets
import android.os.Build
import android.util.Log
import android.view.DisplayCutout
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets

/**
 * Hides the display cutout (camera punch-hole) from the app's WebViews.
 *
 * The app runs immersive fullscreen and its window draws behind the
 * cutout, but Chromium WebView turns the cutout it receives in its window
 * insets into CSS `env(safe-area-inset-*)`. Pages declaring
 * `viewport-fit=cover` that pad by `env(safe-area-inset-top)` (opencode's
 * shell does, in inline styles) then reserve a dead strip under the
 * camera. On the Galaxy Fold cover screen (104 px punch-hole) that strip
 * is the "black top bar"; the inner screen has an under-display camera
 * that reports NO cutout, so the page used the full height there.
 *
 * Flutter puts every platform view (the WebViews) inside a container
 * that is a direct child of the FlutterView (FlutterMutatorView for
 * hybrid composition, PlatformViewWrapper otherwise). Each container gets
 * a listener that strips the cutout before the insets reach its children,
 * so every page sees a zero safe area — handled at the platform level,
 * for every server type, without touching page content. The FlutterView
 * itself still receives the real insets, so Flutter's own UI (drawer,
 * sheets) keeps avoiding the camera.
 */
internal object WebViewCutoutInsets {
    private const val TAG = "WebViewCutoutInsets"

    /**
     * Installs the cutout stripping on every container Flutter adds to
     * [flutterView] (and on any already present). Call once the
     * FlutterView exists, before platform views are created.
     */
    fun install(flutterView: ViewGroup) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return // no cutouts
        for (i in 0 until flutterView.childCount) shield(flutterView.getChildAt(i))
        flutterView.setOnHierarchyChangeListener(
            object : ViewGroup.OnHierarchyChangeListener {
                override fun onChildViewAdded(parent: View, child: View) = shield(child)

                override fun onChildViewRemoved(parent: View, child: View) {}
            },
        )
    }

    private fun shield(container: View) {
        container.setOnApplyWindowInsetsListener { view, insets ->
            // The returned insets are what the container dispatches to its
            // children (the WebView), so strip before applying.
            view.onApplyWindowInsets(withoutDisplayCutout(insets))
        }
        // A WebView that was already handed the real cutout must get a
        // fresh (cutout-free) dispatch, or it keeps the stale safe area.
        container.requestApplyInsets()
    }

    /**
     * [insets] with every trace of the display cutout removed. On API 29+
     * the cutout is replaced by an EMPTY one rather than null: Chromium
     * only updates its safe area when a cutout is present, so a null
     * would leave a previously applied inset in place.
     */
    fun withoutDisplayCutout(insets: WindowInsets): WindowInsets = try {
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
                WindowInsets.Builder(insets)
                    .setInsets(WindowInsets.Type.displayCutout(), Insets.NONE)
                    .setInsetsIgnoringVisibility(WindowInsets.Type.displayCutout(), Insets.NONE)
                    .setDisplayCutout(emptyCutout())
                    .build()
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                WindowInsets.Builder(insets).setDisplayCutout(emptyCutout()).build()
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.P ->
                @Suppress("DEPRECATION")
                insets.consumeDisplayCutout()
            else -> insets
        }
    } catch (e: Exception) {
        // Never break inset dispatch over this: fall back to the real insets.
        Log.w(TAG, "could not strip the display cutout", e)
        insets
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.Q)
    private fun emptyCutout() = DisplayCutout(Insets.NONE, null, null, null, null)
}

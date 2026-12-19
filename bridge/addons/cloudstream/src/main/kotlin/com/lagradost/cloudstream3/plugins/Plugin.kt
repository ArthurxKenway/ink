// Part of ink-cloudstream, GPL-3.0-or-later.
// Written for ink-cloudstream to match the public API of Cloudstream's Android-only
// `com.lagradost.cloudstream3.plugins.Plugin` (app module, GPL-3.0), which plugins extend.
package com.lagradost.cloudstream3.plugins

import android.content.Context

/** The base class of Android Cloudstream plugins; [load] with a context calls [load] without one. */
abstract class Plugin : BasePlugin() {
    @Throws(Throwable::class)
    open fun load(context: Context) {
        load()
    }

    /** Set by plugins that have a settings screen. ink-cloudstream can't show Android screens, so it's never called. */
    var openSettings: ((context: Context) -> Unit)? = null
}

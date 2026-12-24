package app.ink.ink

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.MutableContextWrapper
import android.graphics.Bitmap
import android.net.Uri
import android.os.Message
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.ScriptHandler
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** The Web tab's pages. Each lives here until its tab is closed; Dart shows the open one. */
@SuppressLint("StaticFieldLeak")
object WebTabs {
    private class Tab(val view: WebView) {
        var script: String? = null
        var handler: ScriptHandler? = null
    }

    private val tabs = HashMap<Int, Tab>()

    /** Puts a page in Ink's window. The page itself outlives this. */
    object Factory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
            val holder = FrameLayout(context)
            tabs[(args as Number).toInt()]?.view?.let {
                (it.parent as? ViewGroup)?.removeView(it)
                holder.addView(it, FrameLayout.LayoutParams(-1, -1))
            }
            return object : PlatformView {
                override fun getView(): View = holder
                override fun dispose() = holder.removeAllViews()
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "webProxy") return proxy(call.argument<Int>("port")!!, result)
        if (call.method == "webExitFullscreen") {
            leaveFullscreen()
            return result.success(null)
        }
        val id = call.argument<Int>("id")!!
        if (call.method == "webOpen") {
            tabs[id] = Tab(create(id))
            return result.success(null)
        }
        val tab = tabs[id] ?: return result.success(null)
        val web = tab.view
        when (call.method) {
            "webLoad" -> web.loadUrl(call.argument<String>("url")!!)
            "webScript" -> {
                tab.handler?.remove()
                tab.handler = null
                tab.script = call.argument<String>("code")
                tab.script?.let {
                    if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                        tab.handler = WebViewCompat.addDocumentStartJavaScript(web, it, setOf("*"))
                    }
                }
            }
            "webRun" -> return web.evaluateJavascript(call.argument<String>("code")!!) { result.success(it) }
            "webHidden" -> if (call.argument<Boolean>("hidden") == true) web.onPause() else web.onResume()
            "webReload" -> web.reload()
            "webStop" -> web.stopLoading()
            "webBack" -> web.goBack()
            "webForward" -> web.goForward()
            "webClose" -> {
                tabs.remove(id)
                destroy(web)
            }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun destroy(web: WebView) {
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
    }

    /** Sends pages through Ink's own proxy, which unblocks sites and refuses ads. */
    private fun proxy(port: Int, result: MethodChannel.Result) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) return result.success(false)
        val config = ProxyConfig.Builder().addProxyRule("http://127.0.0.1:$port").build()
        ProxyController.getInstance().setProxyOverride(config, { it.run() }) { result.success(true) }
    }

    private fun event(id: Int, kind: String, vararg more: Pair<String, Any?>) =
        InkNative.send("webEvent", mapOf("id" to id, "kind" to kind, *more))

    @SuppressLint("SetJavaScriptEnabled")
    private fun create(id: Int): WebView {
        val app = InkNative.activity ?: throw IllegalStateException("Ink isn't open")
        val web = WebView(MutableContextWrapper(app))
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            useWideViewPort = true
            loadWithOverviewMode = true
            builtInZoomControls = true
            displayZoomControls = false
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = true
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            allowFileAccess = false
            allowContentAccess = false
            // Sites (Google's sign-in, for one) refuse the "embedded in an app" name.
            userAgentString = userAgentString.replace("; wv)", ")").replace("Version/4.0 ", "")
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)
        web.setBackgroundColor(0xFF0A0D12.toInt())
        web.webViewClient = Client(id)
        web.webChromeClient = Chrome(id)
        web.setDownloadListener { url, agent, _, mime, _ ->
            event(id, "download", "url" to url, "mime" to mime, "agent" to agent, "cookies" to (CookieManager.getInstance().getCookie(url) ?: ""))
        }
        return web
    }

    /** Links that aren't web pages. True when the page itself shouldn't follow [uri]. */
    private fun elsewhere(id: Int, web: WebView, uri: Uri, clicked: Boolean): Boolean {
        when (uri.scheme?.lowercase()) {
            "http", "https", "about", "data", "blob", "javascript" -> return false
            "magnet" -> event(id, "magnet", "url" to uri.toString())
            // An app link: open the web page it names instead, if there is one.
            "intent" -> runCatching { Intent.parseUri(uri.toString(), Intent.URI_INTENT_SCHEME).getStringExtra("browser_fallback_url") }
                .getOrNull()?.takeIf { it.startsWith("http") }?.let(web::loadUrl)
            "mailto", "tel", "sms", "geo" -> if (clicked) {
                try {
                    InkNative.activity?.startActivity(Intent(Intent.ACTION_VIEW, uri))
                } catch (_: ActivityNotFoundException) {
                }
            }
        }
        return true
    }

    private class Client(val id: Int) : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
            elsewhere(id, view, request.url, request.hasGesture())

        override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
            // Older WebViews can't run a script before the page's own; this is as early as they allow.
            tabs[id]?.let { if (it.handler == null) it.script?.let { s -> view.evaluateJavascript(s, null) } }
            event(id, "loading", "on" to true)
        }

        override fun onPageFinished(view: WebView, url: String) = event(id, "loading", "on" to false)

        override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) {
            event(id, "url", "url" to url)
            event(id, "history", "back" to view.canGoBack(), "forward" to view.canGoForward())
        }

        /** Android closed the page's process, usually to free memory. Unhandled, it would close Ink too. */
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            tabs.remove(id)
            destroy(view)
            event(id, "gone")
            return true
        }
    }

    private class Chrome(val id: Int) : WebChromeClient() {
        override fun onReceivedTitle(view: WebView, title: String?) = event(id, "title", "title" to (title ?: ""))

        /** The page wants a new window: find out where it goes, then let Ink decide. */
        override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
            val probe = WebView(view.context)
            var found = false
            fun take(uri: Uri) {
                if (found || uri.scheme == "about") return
                found = true
                if (uri.scheme == "http" || uri.scheme == "https") {
                    event(id, "newWindow", "url" to uri.toString(), "user" to isUserGesture)
                } else {
                    elsewhere(id, view, uri, isUserGesture)
                }
                probe.post { probe.destroy() }
            }
            probe.webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean {
                    take(request.url)
                    return true
                }

                override fun onPageStarted(v: WebView, url: String, favicon: Bitmap?) = take(Uri.parse(url))
            }
            (resultMsg.obj as WebView.WebViewTransport).webView = probe
            resultMsg.sendToTarget()
            // A window the page never sends anywhere would otherwise stay in memory.
            view.postDelayed({
                if (!found) {
                    found = true
                    probe.destroy()
                }
            }, 15_000)
            return true
        }

        override fun onShowFileChooser(view: WebView, done: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
            val shown = InkNative.forResult(params.createIntent()) { status, data ->
                done.onReceiveValue(if (status == Activity.RESULT_OK) FileChooserParams.parseResult(status, data) else null)
            }
            if (!shown) done.onReceiveValue(null)
            return true
        }

        override fun onShowCustomView(view: View, callback: CustomViewCallback) = enterFullscreen(view, callback)
        override fun onHideCustomView() = leaveFullscreen()
    }

    // ------------------------------------------------------------ full-screen video

    private var full: View? = null
    private var fullCallback: WebChromeClient.CustomViewCallback? = null

    private fun enterFullscreen(view: View, callback: WebChromeClient.CustomViewCallback) {
        val window = InkNative.activity?.window
        if (window == null || full != null) return callback.onCustomViewHidden()
        full = view
        fullCallback = callback
        view.setBackgroundColor(0xFF000000.toInt())
        (window.decorView as ViewGroup).addView(view, FrameLayout.LayoutParams(-1, -1))
        bars(false)
        InkNative.send("webFullscreen", true)
    }

    private fun leaveFullscreen() {
        val view = full ?: return
        full = null
        (view.parent as? ViewGroup)?.removeView(view)
        fullCallback?.onCustomViewHidden()
        fullCallback = null
        bars(true)
        InkNative.send("webFullscreen", false)
    }

    @Suppress("DEPRECATION")
    private fun bars(show: Boolean) {
        val window = InkNative.activity?.window ?: return
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                if (show) show(WindowInsets.Type.systemBars()) else hide(WindowInsets.Type.systemBars())
            }
        } else {
            window.decorView.systemUiVisibility = if (show) {
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            } else {
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
            }
        }
    }
}

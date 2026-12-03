package com.sanbo.sanbo

import android.app.Application
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import com.google.ads.mediation.admob.AdMobAdapter
import com.google.android.gms.ads.AdListener
import com.google.android.gms.ads.AdRequest
import com.google.android.gms.ads.AdSize
import com.google.android.gms.ads.AdView
import com.google.android.gms.ads.LoadAdError
import com.google.android.gms.ads.MobileAds
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.CompletableFuture
import kotlin.concurrent.thread

private const val viewType = "sanbo/history_test_banner"

class HistoryTestAdsApplication : Application(), FlutterPlugin {
    private val initialized by lazy {
        CompletableFuture<Boolean>().also { ready ->
            thread(name = "sanbo-test-ads-init") {
                try {
                    MobileAds.initialize(this) { ready.complete(true) }
                } catch (_: RuntimeException) {
                    ready.complete(false)
                }
            }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binding.platformViewRegistry.registerViewFactory(
            viewType,
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
                    HistoryTestAd(context, viewId, args as Int, binding.binaryMessenger, initialized)
            },
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit
}

private class HistoryTestAd(
    context: Context,
    id: Int,
    width: Int,
    messenger: BinaryMessenger,
    initialized: CompletableFuture<Boolean>,
) : PlatformView {
    private val ad = AdView(context)
    private val channel = MethodChannel(messenger, "$viewType/$id")
    private var pending: MethodChannel.Result? = null
    private var disposed = false

    init {
        ad.adUnitId = "ca-app-pub-3940256099942544/9214589741"
        ad.setAdSize(AdSize.getInlineAdaptiveBannerAdSize(width, 64))
        ad.adListener = object : AdListener() {
            override fun onAdLoaded() {
                Log.d("SanboTestBanner", "Google test banner loaded")
                finish(true)
            }
            override fun onAdFailedToLoad(error: LoadAdError) {
                Log.d("SanboTestBanner", "Test banner load failed (code ${error.code})")
                finish(false)
            }
        }
        channel.setMethodCallHandler { call, result ->
            if (call.method != "load") {
                result.notImplemented()
            } else {
                pending = result
                initialized.thenAccept { available ->
                    Handler(Looper.getMainLooper()).post {
                        if (disposed) return@post
                        if (!available) {
                            finish(false)
                            return@post
                        }
                        val extras = Bundle().apply { putString("npa", "1") }
                        val request = AdRequest.Builder()
                            .addNetworkExtrasBundle(AdMobAdapter::class.java, extras)
                            .build()
                        Log.d("SanboTestBanner", "Requesting Google test banner")
                        ad.loadAd(request)
                    }
                }
            }
        }
    }

    private fun finish(loaded: Boolean) {
        pending?.success(loaded)
        pending = null
    }

    override fun getView(): View = ad

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        finish(false)
        ad.destroy()
        Log.d("SanboTestBanner", "Test banner disposed")
    }
}

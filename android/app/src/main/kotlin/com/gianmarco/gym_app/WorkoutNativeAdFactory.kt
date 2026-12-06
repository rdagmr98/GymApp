package com.gianmarco.gym_app

import android.graphics.Color
import android.view.LayoutInflater
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView
import com.google.android.gms.ads.nativead.MediaView
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdView
import io.flutter.plugins.googlemobileads.NativeAdFactory

class WorkoutNativeAdFactory(
    private val layoutInflater: LayoutInflater
) : NativeAdFactory {
    override fun createNativeAd(
        nativeAd: NativeAd,
        customOptions: MutableMap<String, Any>?
    ): NativeAdView {
        // "narrow": slot stretto accanto al pannello serie, layout verticale.
        val narrow = customOptions?.get("narrow") == true
        val layout = if (narrow) R.layout.native_workout_ad_narrow else R.layout.native_workout_ad
        val adView = layoutInflater.inflate(layout, null) as NativeAdView

        val headlineView = adView.findViewById<TextView>(R.id.ad_headline)
        val bodyView = adView.findViewById<TextView>(R.id.ad_body)
        val ctaView = adView.findViewById<Button>(R.id.ad_call_to_action)
        val iconView = adView.findViewById<ImageView>(R.id.ad_app_icon)
        val mediaView = adView.findViewById<MediaView>(R.id.ad_media)
        val advertiserView = adView.findViewById<TextView>(R.id.ad_advertiser)

        adView.headlineView = headlineView
        adView.bodyView = bodyView
        adView.callToActionView = ctaView
        adView.iconView = iconView
        adView.mediaView = mediaView
        adView.advertiserView = advertiserView

        headlineView.text = nativeAd.headline
        bodyView.text = nativeAd.body
        bodyView.visibility = if (nativeAd.body.isNullOrBlank()) View.GONE else View.VISIBLE

        if (nativeAd.callToAction.isNullOrBlank()) {
            ctaView.visibility = View.GONE
        } else {
            ctaView.visibility = View.VISIBLE
            ctaView.text = nativeAd.callToAction
            ctaView.setTextColor(Color.BLACK)
        }

        if (nativeAd.icon == null) {
            iconView.visibility = View.GONE
        } else {
            iconView.visibility = View.VISIBLE
            iconView.setImageDrawable(nativeAd.icon!!.drawable)
        }

        if (nativeAd.advertiser.isNullOrBlank()) {
            advertiserView.visibility = View.GONE
        } else {
            advertiserView.visibility = View.VISIBLE
            advertiserView.text = nativeAd.advertiser
        }

        // Show MediaView only when the ad contains image or video content
        val mediaContent = nativeAd.mediaContent
        if (mediaContent != null) {
            mediaView.mediaContent = mediaContent
            mediaView.visibility = View.VISIBLE
        } else {
            mediaView.visibility = View.GONE
            // senza MediaView l'etichetta "Annuncio" starebbe sopra l'icona: il contenuto scende sotto
            val content = adView.findViewById<View>(R.id.ad_content)
            content.setPadding(0, (16 * adView.resources.displayMetrics.density).toInt(), 0, 0)
        }
        // slot stretto (128x200) con la MediaView: restano solo titolo e pulsante, il resto verrebbe tagliato
        if (narrow && mediaContent != null) {
            bodyView.visibility = View.GONE
            advertiserView.visibility = View.GONE
        }

        adView.setNativeAd(nativeAd)
        return adView
    }
}

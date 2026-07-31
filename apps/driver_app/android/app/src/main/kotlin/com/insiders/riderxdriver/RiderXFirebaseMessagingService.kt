package com.insiders.riderxdriver

import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

/**
 * Exibe ofertas de corrida nativamente antes de iniciar o isolate Flutter.
 * Assim a chamada aparece como heads-up mesmo com outro app em primeiro plano,
 * com o Rider X em segundo plano ou com o processo ainda não carregado.
 */
class RiderXFirebaseMessagingService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        val data = remoteMessage.data
        val isRideOffer = data["event_type"] == "ride_offer_created" ||
            data["screen"] == "ride_offer"

        if (isRideOffer) {
            RiderXRideOfferNotification.show(applicationContext, data)
        }

        // Mantém o fluxo do FlutterFire para Realtime, métricas e demais pushes.
        super.onMessageReceived(remoteMessage)
    }
}

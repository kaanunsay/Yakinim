/**
 * Yakınım — Cloud Functions
 *
 * 1. yasliyiUyandir: Akraba `aileler/{kod}/istek` altına bağlantı isteği yazınca
 *    yaşlının Android telefonuna yüksek öncelikli FCM "wake_up" data mesajı gönderir.
 *    Telefondaki native WakeUpReceiver uygulamayı (kapalı olsa bile) öne getirir.
 *
 * 2. turnSunuculari: Oda üyelerine Cloudflare TURN için kısa ömürlü
 *    kimlik bilgileri döner. Farklı ağlarda (mobil veri ↔ Wi-Fi) bağlantıyı sağlar.
 */
const { onValueWritten } = require("firebase-functions/v2/database");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const admin = require("firebase-admin");

admin.initializeApp();

const BOLGE = "europe-west1";
const RTDB_INSTANCE = "yakinim-2d372-default-rtdb";
const RTDB_URL = `https://${RTDB_INSTANCE}.europe-west1.firebasedatabase.app`;

const CF_TURN_KEY_ID = defineSecret("CF_TURN_KEY_ID");
const CF_TURN_API_TOKEN = defineSecret("CF_TURN_API_TOKEN");

// ─── 1. Yaşlı cihazını uyandır ────────────────────────────────────────────────
exports.yasliyiUyandir = onValueWritten(
  { ref: "/aileler/{kod}/istek", instance: RTDB_INSTANCE, region: BOLGE },
  async (event) => {
    const once = event.data.before.val();
    const sonra = event.data.after.val();
    if (!sonra || sonra.durum !== "baglan") return;
    // Aynı oturum için tekrar gönderme
    if (once && once.sessionId === sonra.sessionId) return;

    const odaRef = event.data.after.ref.parent;
    const tokenSnap = await odaRef.child("yasli/fcm_token").get();
    const token = tokenSnap.val();
    if (typeof token !== "string" || token.length === 0) {
      logger.warn("Yaşlı FCM token yok", { kod: event.params.kod });
      return;
    }

    try {
      await admin.messaging().send({
        token,
        data: {
          type: "wake_up",
          kod: String(event.params.kod),
          sessionId: String(sonra.sessionId || ""),
        },
        android: {
          priority: "high",
          ttl: 60 * 1000, // 1 dk içinde ulaşmazsa anlamı yok
        },
      });
      logger.info("Wake-up gönderildi", { kod: event.params.kod });
    } catch (e) {
      logger.error("Wake-up gönderilemedi", { kod: event.params.kod, hata: e.message });
      if (
        e.code === "messaging/registration-token-not-registered" ||
        e.code === "messaging/invalid-registration-token"
      ) {
        await odaRef.child("yasli/fcm_token").remove();
      }
    }
  }
);

// ─── 2. TURN sunucuları ───────────────────────────────────────────────────────
exports.turnSunuculari = onCall(
  { region: BOLGE, secrets: [CF_TURN_KEY_ID, CF_TURN_API_TOKEN] },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Oturum gerekli.");
    }
    const kod = String((request.data && request.data.kod) || "");
    if (!/^\d{6}$/.test(kod)) {
      throw new HttpsError("invalid-argument", "Geçersiz kod.");
    }

    // Yalnızca bu ailenin üyeleri TURN bilgisi alabilir
    const uye = await admin
      .app()
      .database(RTDB_URL)
      .ref(`aileler/${kod}/uyeler/${request.auth.uid}`)
      .get();
    if (!uye.exists()) {
      throw new HttpsError("permission-denied", "Bu aileye üye değilsiniz.");
    }

    const yanit = await fetch(
      `https://rtc.live.cloudflare.com/v1/turn/keys/${CF_TURN_KEY_ID.value()}/credentials/generate-ice-servers`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${CF_TURN_API_TOKEN.value()}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ ttl: 24 * 60 * 60 }),
      }
    );
    if (!yanit.ok) {
      logger.error("Cloudflare TURN hatası", { durum: yanit.status });
      throw new HttpsError("unavailable", "TURN bilgisi alınamadı.");
    }

    const json = await yanit.json();
    let liste = json.iceServers;
    if (!Array.isArray(liste)) liste = liste ? [liste] : [];

    // Tarayıcılar 53 numaralı portu engeller; bu adresler bağlantıyı yavaşlatır
    const iceServers = liste
      .map((s) => {
        const urls = (Array.isArray(s.urls) ? s.urls : [s.urls]).filter(
          (u) => typeof u === "string" && !/:53(\?|$)/.test(u)
        );
        return { ...s, urls };
      })
      .filter((s) => s.urls.length > 0);

    return { iceServers };
  }
);

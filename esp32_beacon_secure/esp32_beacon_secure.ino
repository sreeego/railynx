/*
 * RailNav / RAILYNX -- Authenticated ESP32 Coach Beacon
 *
 * Implements HMAC-SHA256 authenticated advertisement with monotonic counter
 * for replay attack protection against spoofed beacons.
 *
 * Manufacturer Data Format (Total 14 bytes):
 *   Byte [0..1]  : Company ID 0xFFFF
 *   Byte [2..6]  : Train ID (ASCII, 5 bytes, NUL-padded if shorter)
 *   Byte [7]     : Coach ID (1 byte ASCII)
 *   Byte [8..9]  : Monotonic Counter (uint16_t, little-endian)
 *   Byte [10..13]: Truncated HMAC-SHA256 (first 4 bytes)
 *
 * Flutter Counterpart:
 *   lib/beacon_auth.dart
 */

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEAdvertising.h>
#include "mbedtls/md.h"

// ============================================================
// CONFIGURATION
// ============================================================

#define COACH_ID      "B"                   // Change for each coach: A, B, C...
#define TRAIN_ID      "16792"               // Same train number on every beacon
#define SHARED_SECRET "CHANGE_ME_SHARED_SECRET"   // Pre-shared key provisioned for this deployment

// BLE advertising interval: 160 * 0.625 ms = 100 ms
#define ADV_INTERVAL  160

// Rolling counter advance interval in seconds
#define COUNTER_STEP_SECONDS 10

static uint16_t adv_counter = 0;
static BLEAdvertising* pAdvertising = nullptr;

void updateAdvertisement() {
  BLEAdvertisementData advData;
  advData.setFlags(0x06); // General discoverable + BLE only

  // Prepare 8-byte authentication payload:
  // [0..4] = trainBytes (5B)
  // [5]    = coachByte (1B)
  // [6..7] = counter (2B little-endian)
  uint8_t authData[8] = {0};
  size_t trainLen = strlen(TRAIN_ID);
  if (trainLen > 5) trainLen = 5;
  memcpy(authData, TRAIN_ID, trainLen);
  authData[5] = (uint8_t)COACH_ID[0];
  authData[6] = (uint8_t)(adv_counter & 0xFF);
  authData[7] = (uint8_t)((adv_counter >> 8) & 0xFF);

  // Compute HMAC-SHA256
  uint8_t hmacOutput[32] = {0};
  mbedtls_md_context_t ctx;
  mbedtls_md_type_t md_type = MBEDTLS_MD_SHA256;
  const size_t keyLength = strlen(SHARED_SECRET);

  mbedtls_md_init(&ctx);
  mbedtls_md_setup(&ctx, mbedtls_md_info_from_type(md_type), 1);
  mbedtls_md_hmac_starts(&ctx, (const unsigned char*)SHARED_SECRET, keyLength);
  mbedtls_md_hmac_update(&ctx, (const unsigned char*)authData, 8);
  mbedtls_md_hmac_finish(&ctx, hmacOutput);
  mbedtls_md_free(&ctx);

  // Build 14-byte manufacturer data:
  // [0..1]   = 0xFF 0xFF (Company ID prefix)
  // [2..9]   = authData (8 bytes: train + coach + counter)
  // [10..13] = hmacOutput[0..3] (4 bytes truncated MAC)
  char rawMfg[14];
  rawMfg[0] = (char)0xFF;
  rawMfg[1] = (char)0xFF;
  for (int i = 0; i < 8; i++) {
    rawMfg[2 + i] = (char)authData[i];
  }
  for (int i = 0; i < 4; i++) {
    rawMfg[10 + i] = (char)hmacOutput[i];
  }

#if defined(ESP_ARDUINO_VERSION_MAJOR) && (ESP_ARDUINO_VERSION_MAJOR >= 3)
  // ESP32 Arduino Core 3.x uses Arduino String
  advData.setManufacturerData(String(rawMfg, 14));
  advData.setName("RN-" + String(COACH_ID));
#else
  // ESP32 Arduino Core 2.x uses std::string
  advData.setManufacturerData(std::string(rawMfg, 14));
  advData.setName(("RN-" + String(COACH_ID)).c_str());
#endif

  pAdvertising->setAdvertisementData(advData);
}

void setup() {
  Serial.begin(115200);

  String deviceName = "RailNav-Coach-" + String(COACH_ID);
  BLEDevice::init(deviceName.c_str());

  pAdvertising = BLEDevice::getAdvertising();
  pAdvertising->setMinInterval(ADV_INTERVAL);
  pAdvertising->setMaxInterval(ADV_INTERVAL);

  updateAdvertisement();
  pAdvertising->start();

  Serial.println();
  Serial.println("================================");
  Serial.println("  RAILYNX SECURE BLE BEACON");
  Serial.println("================================");
  Serial.print("Train       : "); Serial.println(TRAIN_ID);
  Serial.print("Coach       : "); Serial.println(COACH_ID);
  Serial.print("Device name : "); Serial.println(deviceName);
  Serial.println("Protocol    : HMAC-SHA256 Truncated 4B");
  Serial.println("Advertising started.");
  Serial.println("================================");
}

void loop() {
  delay(COUNTER_STEP_SECONDS * 1000);
  adv_counter++;
  updateAdvertisement();
}

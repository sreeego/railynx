/*
 * RailNav -- ESP32 Coach Beacon
 *
 * Compatible with the existing RailNav Flutter app.
 *
 * Advertisement manufacturer data remains:
 *
 *   [0xFF][0xFF][TRAIN_ID][COACH_ID]
 *
 * DO NOT change this payload format unless the Flutter app
 * is also modified.
 */

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEAdvertising.h>
#include <esp_sleep.h>

// ============================================================
// CONFIGURATION
// ============================================================

#define COACH_ID  "S2"        // Change for each coach: A, B, C...
#define TRAIN_ID  "16381"    // Same train number on every beacon

// BLE advertising interval.
// BLE interval unit = 0.625 ms.
//
// 160 = 100 ms
// 320 = 200 ms
//
// 160 gives more frequent RSSI samples and faster detection.
#define ADV_INTERVAL 160

// ============================================================
// SETUP
// ============================================================

void setup() {

  Serial.begin(115200);

  // ----------------------------------------------------------
  // BLE device name
  // ----------------------------------------------------------

  String deviceName =
      "RailNav-Coach-" + String(COACH_ID);

  BLEDevice::init(deviceName.c_str());

  BLEAdvertising* advertising =
      BLEDevice::getAdvertising();

  // ----------------------------------------------------------
  // Advertisement data
  // ----------------------------------------------------------

  BLEAdvertisementData advData;

  // General discoverable + BLE only
  advData.setFlags(0x06);

  // ----------------------------------------------------------
  // IMPORTANT:
  // Keep this payload EXACTLY compatible with the app.
  //
  // [FF FF][TRAIN_ID][COACH_ID]
  // ----------------------------------------------------------

  String payload;

  // Project/test company ID
  payload += (char)0xFF;
  payload += (char)0xFF;

  // Train number
  payload += TRAIN_ID;

  // Coach identifier
  payload += COACH_ID;

#if defined(ESP_ARDUINO_VERSION_MAJOR) && (ESP_ARDUINO_VERSION_MAJOR >= 3)
  // ESP32 Arduino Core 3.x uses Arduino String
  advData.setManufacturerData(payload);
  advData.setName("RN-" + String(COACH_ID));
#else
  // ESP32 Arduino Core 2.x uses std::string
  advData.setManufacturerData(std::string(payload.c_str(), payload.length()));
  advData.setName(("RN-" + String(COACH_ID)).c_str());
#endif

  // ----------------------------------------------------------
  // Advertising interval
  // ----------------------------------------------------------

  advertising->setMinInterval(ADV_INTERVAL);
  advertising->setMaxInterval(ADV_INTERVAL);

  // Apply advertisement data
  advertising->setAdvertisementData(advData);

  // ----------------------------------------------------------
  // Start advertising
  // ----------------------------------------------------------

  advertising->start();

  // ----------------------------------------------------------
  // Serial information
  // ----------------------------------------------------------

  Serial.println();
  Serial.println("================================");
  Serial.println("       RAILYNX BLE BEACON");
  Serial.println("================================");

  Serial.print("Train       : ");
  Serial.println(TRAIN_ID);

  Serial.print("Coach       : ");
  Serial.println(COACH_ID);

  Serial.print("Device name : ");
  Serial.println(deviceName);

  Serial.println("Payload     : FF FF + TRAIN + COACH");
  Serial.println("Interval    : 100 ms");

  Serial.println("Advertising started.");
  Serial.println("================================");
}


// ============================================================
// LOOP
// ============================================================

void loop() {

  // BLE advertising is handled by the ESP32 BLE stack.
  // Nothing else is required here.

  delay(1000);
}
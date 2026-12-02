# RAILYNX

**An assistive railway navigation system that helps visually impaired passengers find their coach and move around a train, using Bluetooth beacons and smartphone motion sensors.**

---

## About the Project

Boarding a train is hard for visually impaired passengers. Coach numbers, platform signage and seat boards are all visual, and railway stations are crowded and noisy. Most existing navigation solutions rely on GPS, which does not work reliably inside stations and coaches.

RAILYNX solves this with low-cost hardware and a phone app:

1. A small **ESP32 beacon** is placed in each coach and broadcasts its coach ID over Bluetooth Low Energy (BLE).
2. The **RAILYNX Android app** picks up the beacon signals, filters the signal strength (RSSI) and combines it with the phone's motion sensors to estimate which coach the passenger is at and how far away it is.
3. The app guides the passenger with **voice instructions and haptic (vibration) feedback**, so no screen interaction is needed.

Developed as a final-year B.Tech major project at Mar Baselios College of Engineering and Technology (MBCET), Thiruvananthapuram.

## Where Can It Be Used?

- **Railway stations and platforms**: helping a passenger find the correct coach of an arriving train.
- **Inside trains**: walking along a train to reach a specific coach or berth.
- **Metro and suburban rail**: any rail system where coaches can carry a small beacon.
- **Other indoor spaces**: the same approach works in bus terminals, airports, hospitals and other places where GPS is unreliable and fixed beacons can be installed.
- **Accessibility research**: the app logs RSSI data, making it usable as a testbed for BLE indoor localization.

## Features

- **Coach detection** using BLE beacons that broadcast the coach ID
- **Accurate localization** by fusing filtered RSSI with phone motion sensors (adaptive filtering, Bayesian estimation, HMM smoothing, particle filter, dead reckoning)
- **Distance estimation** using a trained model that maps signal strength to distance
- **Voice and haptic guidance** designed for eyes-free use
- **E-ticket scanning**: scan an IRCTC ticket PDF, read it with OCR and extract train, class and passenger details automatically
- **Live train status via SMS** using Indian Railways' official service (SMS `SPOT <train number>` to 139), with no internet needed
- **Secure beacons**: optional signed beacon messages (HMAC-SHA256) that prevent spoofing by fake beacons
- **Data logging** of RSSI readings for experiments and analysis

## Tech Stack

| Area | Technology |
|---|---|
| Mobile app | Flutter (Dart), Android |
| Beacon firmware | ESP32, Arduino framework, BLE |
| Localization | RSSI filtering, Bayesian estimation, HMM, particle filter, IMU dead reckoning |
| Ticket reading | Gemini OCR, custom ticket parser |
| Security | HMAC-SHA256 signed beacon payloads |

## Getting Started

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (stable channel) and Android SDK
- An Android phone with Bluetooth Low Energy (USB debugging enabled)
- [Arduino IDE](https://www.arduino.cc/en/software) with ESP32 board support installed
- One or more ESP32 boards to use as beacons
- A Gemini API key (only needed for the ticket scanning feature)

### 1. Clone the repository

```bash
git clone https://github.com/sreeego/railynx.git
cd railynx
```

### 2. Flash the beacon

1. Open `esp32_beacon/esp32_beacon.ino` in the Arduino IDE.
2. Select your ESP32 board and port under **Tools**.
3. Set a unique coach ID for each beacon in the sketch.
4. Click **Upload**.

For secure beacons, use `esp32_beacon_secure/esp32_beacon_secure.ino` instead and set your own shared secret in both the firmware and the app. Never commit a real secret to the repository.

### 3. Build and run the app

```bash
cd rssi_logger_app
flutter pub get
flutter doctor        # confirm Android toolchain is ready
flutter run           # with your phone connected
```

To build an installable APK:

```bash
flutter build apk --release
```

The APK will be at `build/app/outputs/flutter-apk/app-release.apk`.

On Windows, `build_and_install.ps1` builds the app and installs it on a connected device in one step.

### 4. Configure the ticket scanner (optional)

Add your own Gemini API key where the OCR service expects it (see `lib/gemini_ocr_service.dart`). Do not commit the key.

### 5. Permissions

On first launch, grant the app Bluetooth, Location (required by Android for BLE scanning), Motion sensor and SMS permissions.

### 6. Run the tests

```bash
cd rssi_logger_app
flutter test
```

## Usage

1. Place the beacons in the coaches and power them on.
2. Open the app and grant the required permissions.
3. Optionally scan your e-ticket to load your train, coach and berth.
4. Start detection and follow the voice and vibration guidance to your coach.

## Screenshots

<p align="center">
  <img src="screenshots/detection.png" width="220" alt="Live coach detection" />
  <img src="screenshots/ticket_scan.png" width="220" alt="Ticket scanning" />
  <img src="screenshots/settings.png" width="220" alt="Settings" />
</p>

## License

Add a license of your choice (for example MIT) before making the repository public.

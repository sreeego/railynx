# RAILYNX Experimental Evaluation & Measurement Protocol

This directory contains standardized experimental datasets and templates for physical measurement trials of the **RAILYNX** assistive railway coach identification and localization system.

> **CRITICAL ACADEMIC REQUIREMENT:**
> Do NOT invent or fabricate experimental numbers. Real hardware measurements must be collected using physical ESP32 beacons and an Android test phone. Synthetic datasets must be strictly segregated from real deployment trials.

---

## 1. Experiment Dataset Schema

| CSV File | Metric Measured | Key Quantities |
|---|---|---|
| `ble_latency.csv` | Beacon detection latency | Beacon start time, scan callback time, decision time, P95/median latency |
| `rssi_distance.csv` | RSSI stability vs distance | Raw RSSI, Adaptive filter RSSI, variance, line-of-sight / obstruction |
| `coach_accuracy.csv` | Coach identification accuracy | Actual coach, predicted coach, time to correct decision, confidence |
| `localization_error.csv`| Spatial localization error | Ground truth $(x,y)$, estimated $(x,y)$, Euclidean error, MAE, RMSE |
| `pdr_drift.csv` | IMU / PDR dead reckoning drift | Walking distance, endpoint drift error $(m)$, step count |
| `end_to_end_latency.csv`| Complete pipeline response times | ML Kit OCR, Gemini vision API, parser, BLE scan, TTS/Haptic response |
| `metadata.csv` | Trial environment metadata | Device model, Android OS version, beacon firmware, test environment |

---

## 2. Statistical Formulas & Metrics

### A. Coach Identification Accuracy
$$\text{Accuracy} = \frac{\sum_{i=1}^{N} \mathbb{I}(\text{predicted}_i = \text{actual}_i)}{N} \times 100\%$$
Where:
- $N$ = total number of independent physical trials
- $\mathbb{I}$ = indicator function (1 if match, 0 if mismatch)

### B. Spatial Localization Errors
- **Mean Absolute Error (MAE):**
  $$\text{MAE} = \frac{1}{N}\sum_{i=1}^N \sqrt{(x_{\text{pred}, i} - x_{\text{gt}, i})^2 + (y_{\text{pred}, i} - y_{\text{gt}, i})^2}$$
- **Root Mean Square Error (RMSE):**
  $$\text{RMSE} = \sqrt{\frac{1}{N}\sum_{i=1}^N \left[(x_{\text{pred}, i} - x_{\text{gt}, i})^2 + (y_{\text{pred}, i} - y_{\text{gt}, i})^2\right]}$$
- **95th Percentile (P95):** The 95th quantile of sorted error distances.

### C. Latency Statistics
For all latency measurements (BLE detection, Gemini network, TTS response):
- **Mean** ($\mu$) and **Standard Deviation** ($\sigma$)
- **Median** (50th percentile)
- **P95** (95th percentile, critical for real-time safety guarantees)
- **Maximum** worst-case latency

---

## 3. Physical Measurement Procedures

### Procedure 1: BLE Detection Latency
1. Power on ESP32 beacon with timestamp synchronized or recorded via serial monitor.
2. Observe time of first scan callback on Flutter application.
3. Compute detection latency: $\Delta t = t_{\text{decision}} - t_{\text{adv\_start}}$.
4. Repeat for at least 30 trials at varying distances (1m, 3m, 5m).

### Procedure 2: RSSI Stability Characterization
1. Mount ESP32 beacon at 1.5m height (typical coach door/window height).
2. Position Android phone at fixed ground truth distances: **0.5m, 1.0m, 2.0m, 3.0m, 5.0m, 8.0m**.
3. Collect 100 consecutive RSSI samples at each distance.
4. Record both raw RSSI and adaptive filter output.
5. Compute standard deviation of raw vs. filtered signal.

### Procedure 3: Authenticated vs Spoofed Beacon Attack Rejection
1. Configure genuine beacon with `SHARED_SECRET` in `esp32_beacon_secure.ino`.
2. Configure rogue beacon with wrong key or replaying captured packets.
3. Verify Flutter app marks genuine beacon as `VERIFIED COACH (HMAC-SHA256)`.
4. Verify rogue/replayed beacon is rejected with `UNVERIFIED / SECURITY ALERT`.

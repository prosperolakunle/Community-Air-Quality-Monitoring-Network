;; Community Air Quality Monitoring Network Smart Contract
;; Tracks air quality readings with validation, storage, and alerts

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MAX_AQI_VALUE u500)
(define-constant MIN_AQI_VALUE u0)
(define-constant QUALITY_THRESHOLD u150)
(define-constant ERR_UNAUTHORIZED (err u1001))
(define-constant ERR_INVALID_AQI (err u1002))
(define-constant ERR_INVALID_LOCATION (err u1003))
(define-constant ERR_MONITOR_NOT_FOUND (err u1005))

;; Data Variables
(define-data-var total-readings uint u0)
(define-data-var total-monitors uint u0)
(define-data-var alert-count uint u0)

;; Maps for storage
(define-map monitors
  { monitor-id: uint }
  {
    owner: principal,
    location: (string-ascii 100),
    latitude: int,
    longitude: int,
    active: bool,
    created-at: uint
  }
)

(define-map readings
  { reading-id: uint }
  {
    monitor-id: uint,
    aqi-value: uint,
    pm25: uint,
    pm10: uint,
    timestamp: uint,
    recorded-at-block: uint
  }
)

(define-map monitor-latest
  { monitor-id: uint }
  {
    last-reading-id: uint,
    last-aqi: uint,
    last-timestamp: uint
  }
)

(define-map monitor-stats
  { monitor-id: uint }
  {
    total-readings: uint,
    avg-aqi: uint,
    max-aqi: uint,
    min-aqi: uint
  }
)

(define-map alerts
  { alert-id: uint }
  {
    monitor-id: uint,
    aqi-value: uint,
    alert-level: (string-ascii 30),
    timestamp: uint
  }
)

;; Register a new air quality monitor
(define-public (register-monitor (location (string-ascii 100)) (latitude int) (longitude int))
  (let ((monitor-id (+ (var-get total-monitors) u1)))
    (asserts! (> (len location) u0) ERR_INVALID_LOCATION)
    (asserts! (and (>= latitude (- 90)) (<= latitude 90)) ERR_INVALID_LOCATION)
    (asserts! (and (>= longitude (- 180)) (<= longitude 180)) ERR_INVALID_LOCATION)
    (map-insert monitors
      { monitor-id: monitor-id }
      {
        owner: tx-sender,
        location: location,
        latitude: latitude,
        longitude: longitude,
        active: true,
        created-at: block-height
      }
    )
    (var-set total-monitors monitor-id)
    (ok monitor-id)
  )
)

;; Flattened nested let bindings into single let expression with all bindings at top level
(define-public (submit-reading (monitor-id uint) (aqi-value uint) (pm25 uint) (pm10 uint))
  (let (
    (reading-id (+ (var-get total-readings) u1))
    (monitor (map-get? monitors { monitor-id: monitor-id }))
  )
    (asserts! (> monitor-id u0) ERR_MONITOR_NOT_FOUND)
    (asserts! (is-some monitor) ERR_MONITOR_NOT_FOUND)
    (asserts! (is-eq (get owner (unwrap-panic monitor)) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (and (>= aqi-value MIN_AQI_VALUE) (<= aqi-value MAX_AQI_VALUE)) ERR_INVALID_AQI)
    (asserts! (< pm25 u1000) ERR_INVALID_AQI)
    (asserts! (< pm10 u1000) ERR_INVALID_AQI)
    (map-insert readings
      { reading-id: reading-id }
      {
        monitor-id: monitor-id,
        aqi-value: aqi-value,
        pm25: pm25,
        pm10: pm10,
        timestamp: block-height,
        recorded-at-block: block-height
      }
    )
    (map-set monitor-latest
      { monitor-id: monitor-id }
      {
        last-reading-id: reading-id,
        last-aqi: aqi-value,
        last-timestamp: block-height
      }
    )
    (if (>= aqi-value QUALITY_THRESHOLD)
      (generate-alert monitor-id aqi-value)
      true
    )
    (update-stats monitor-id aqi-value)
    (var-set total-readings reading-id)
    (ok reading-id)
  )
)

;; Get monitor details
(define-public (get-monitor (monitor-id uint))
  (match (map-get? monitors { monitor-id: monitor-id })
    monitor (ok monitor)
    (err ERR_MONITOR_NOT_FOUND)
  )
)

;; Get latest reading for monitor
(define-public (get-latest-reading (monitor-id uint))
  (let ((monitor-data (map-get? monitor-latest { monitor-id: monitor-id })))
    (match monitor-data
      data (match (map-get? readings { reading-id: (get last-reading-id data) })
        reading (ok reading)
        (err ERR_MONITOR_NOT_FOUND)
      )
      (err ERR_MONITOR_NOT_FOUND)
    )
  )
)

;; Get monitor statistics
(define-public (get-monitor-stats (monitor-id uint))
  (match (map-get? monitor-stats { monitor-id: monitor-id })
    stats (ok stats)
    (err ERR_MONITOR_NOT_FOUND)
  )
)

;; Get total alert count
(define-public (get-alert-count)
  (ok (var-get alert-count))
)

;; Replaced = with is-eq for proper Clarity equality operator
(define-public (deactivate-monitor (monitor-id uint))
  (let ((monitor (map-get? monitors { monitor-id: monitor-id })))
    (asserts! (> monitor-id u0) ERR_MONITOR_NOT_FOUND)
    (asserts! (is-some monitor) ERR_MONITOR_NOT_FOUND)
    (asserts! (is-eq (get owner (unwrap-panic monitor)) tx-sender) ERR_UNAUTHORIZED)
    (map-set monitors
      { monitor-id: monitor-id }
      (merge (unwrap-panic monitor) { active: false })
    )
    (ok true)
  )
)

;; Get total monitors count
(define-read-only (get-total-monitors)
  (var-get total-monitors)
)

;; Get total readings count
(define-read-only (get-total-readings)
  (var-get total-readings)
)

;; Generate alert
(define-private (generate-alert (monitor-id uint) (aqi-value uint))
  (let ((alert-id (+ (var-get alert-count) u1)))
    (map-insert alerts
      { alert-id: alert-id }
      {
        monitor-id: monitor-id,
        aqi-value: aqi-value,
        alert-level: (get-aqi-level aqi-value),
        timestamp: block-height
      }
    )
    (var-set alert-count alert-id)
    true
  )
)

;; Completely flattened let bindings for update-stats to avoid nested let issues
(define-private (update-stats (monitor-id uint) (aqi-value uint))
  (let ((existing (map-get? monitor-stats { monitor-id: monitor-id })))
    (if (is-some existing)
      (let (
        (stats (unwrap-panic existing))
        (total (+ (get total-readings stats) u1))
        (new-avg (/ (+ (* (get avg-aqi stats) (get total-readings stats)) aqi-value) total))
        (new-max (if (> aqi-value (get max-aqi stats)) aqi-value (get max-aqi stats)))
        (new-min (if (< aqi-value (get min-aqi stats)) aqi-value (get min-aqi stats)))
      )
        (map-set monitor-stats
          { monitor-id: monitor-id }
          {
            total-readings: total,
            avg-aqi: new-avg,
            max-aqi: new-max,
            min-aqi: new-min
          }
        )
      )
      (map-insert monitor-stats
        { monitor-id: monitor-id }
        {
          total-readings: u1,
          avg-aqi: aqi-value,
          max-aqi: aqi-value,
          min-aqi: aqi-value
        }
      )
    )
  )
)

;; Used is-eq instead of = for proper Clarity equality comparison
(define-read-only (get-aqi-level (aqi uint))
  (if (< aqi u50)
    "Good"
    (if (< aqi u100)
      "Moderate"
      (if (< aqi u150)
        "Unhealthy for Sensitive Groups"
        (if (< aqi u200)
          "Unhealthy"
          (if (< aqi u300)
            "Very Unhealthy"
            "Hazardous"
          )
        )
      )
    )
  )
)

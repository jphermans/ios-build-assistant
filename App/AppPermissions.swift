import Foundation

/// Privacy permissions that can be requested in a New Project prompt. When a
/// prompt mentions one of these capabilities, the matching Info.plist usage
/// description keys are written into the generated project.yml (so the created
/// app does not crash on first access) and the coding agent is told to request
/// the permission properly and handle denial.
enum AppPermission: String, CaseIterable, Codable, Hashable, Identifiable {
    case camera
    case microphone
    case photoLibrary
    case photoLibraryAdd
    case locationWhenInUse
    case locationAlways
    case contacts
    case calendars
    case reminders
    case health
    case bluetooth
    case motion
    case speech
    case faceID
    case tracking
    case localNetwork
    case siri
    case nfc
    case homeKit
    case appleMusic
    case calendarsWriteOnly
    case healthClinical
    case focusStatus
    case financialData
    case nearbyInteraction
    case sensorKit
    case voIP
    case criticalMessaging
    case fallDetection
    case identity
    case videoSubscriberAccount
    case gkFriendList
    case locationTemporary
    case notifications

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .camera: return "Camera"
        case .microphone: return "Microphone"
        case .photoLibrary: return "Photo Library"
        case .photoLibraryAdd: return "Save to Photos"
        case .locationWhenInUse: return "Location (When In Use)"
        case .locationAlways: return "Location (Always)"
        case .contacts: return "Contacts"
        case .calendars: return "Calendar"
        case .reminders: return "Reminders"
        case .health: return "Health"
        case .bluetooth: return "Bluetooth"
        case .motion: return "Motion & Fitness"
        case .speech: return "Speech Recognition"
        case .faceID: return "Face ID"
        case .tracking: return "App Tracking"
        case .localNetwork: return "Local Network"
        case .siri: return "Siri"
        case .nfc: return "NFC"
        case .homeKit: return "HomeKit"
        case .appleMusic: return "Apple Music / Media Library"
        case .calendarsWriteOnly: return "Calendar (Write Only)"
        case .healthClinical: return "Health Records"
        case .focusStatus: return "Focus Status"
        case .financialData: return "Financial Data"
        case .nearbyInteraction: return "Nearby Interaction"
        case .sensorKit: return "SensorKit"
        case .voIP: return "VoIP / Internet Calls"
        case .criticalMessaging: return "Critical Messaging"
        case .fallDetection: return "Fall Detection"
        case .identity: return "Device Identity / Attestation"
        case .videoSubscriberAccount: return "TV Provider"
        case .gkFriendList: return "Game Center Friends"
        case .locationTemporary: return "Temporary Full Accuracy Location"
        case .notifications: return "Notifications"
        }
    }

    /// All Info.plist usage-description keys required for this permission.
    /// Notifications need no key (empty array).
    var infoPlistKeys: [String] {
        switch self {
        case .camera: return ["NSCameraUsageDescription"]
        case .microphone: return ["NSMicrophoneUsageDescription"]
        case .photoLibrary: return ["NSPhotoLibraryUsageDescription"]
        case .photoLibraryAdd: return ["NSPhotoLibraryAddUsageDescription"]
        case .locationWhenInUse: return ["NSLocationWhenInUseUsageDescription"]
        case .locationAlways: return ["NSLocationAlwaysAndWhenInUseUsageDescription", "NSLocationWhenInUseUsageDescription"]
        case .contacts: return ["NSContactsUsageDescription"]
        case .calendars: return ["NSCalendarsFullAccessUsageDescription", "NSCalendarsUsageDescription"]
        case .calendarsWriteOnly: return ["NSCalendarsWriteOnlyAccessUsageDescription"]
        case .reminders: return ["NSRemindersFullAccessUsageDescription", "NSRemindersUsageDescription"]
        case .health: return ["NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription"]
        case .healthClinical: return ["NSHealthClinicalHealthRecordsShareUsageDescription"]
        case .bluetooth: return ["NSBluetoothAlwaysUsageDescription", "NSBluetoothPeripheralUsageDescription"]
        case .motion: return ["NSMotionUsageDescription"]
        case .speech: return ["NSSpeechRecognitionUsageDescription"]
        case .faceID: return ["NSFaceIDUsageDescription"]
        case .tracking: return ["NSUserTrackingUsageDescription"]
        case .localNetwork: return ["NSLocalNetworkUsageDescription"]
        case .siri: return ["NSSiriUsageDescription"]
        case .nfc: return ["NFCReaderUsageDescription"]
        case .homeKit: return ["NSHomeKitUsageDescription"]
        case .appleMusic: return ["NSAppleMusicUsageDescription"]
        case .focusStatus: return ["NSFocusStatusUsageDescription"]
        case .financialData: return ["NSFinancialDataUsageDescription"]
        case .nearbyInteraction: return ["NSNearbyInteractionUsageDescription"]
        case .sensorKit: return ["NSSensorKitUsageDescription"]
        case .voIP: return ["NSVoIPUsageDescription"]
        case .criticalMessaging: return ["NSCriticalMessagingUsageDescription"]
        case .fallDetection: return ["NSFallDetectionUsageDescription"]
        case .identity: return ["NSIdentityUsageDescription"]
        case .videoSubscriberAccount: return ["NSVideoSubscriberAccountUsageDescription"]
        case .gkFriendList: return ["NSGKFriendListUsageDescription"]
        case .locationTemporary: return ["NSLocationTemporaryUsageDescription"]
        case .notifications: return []
        }
    }

    /// Primary Info.plist usage-description key (nil for notifications).
    var infoPlistKey: String? { infoPlistKeys.first }

    func purpose(appName: String) -> String {
        let app = appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "This app" : appName
        switch self {
        case .camera: return "\(app) uses the camera to take photos, record video or scan codes when you choose."
        case .microphone: return "\(app) uses the microphone to record audio and voice notes you create."
        case .photoLibrary: return "\(app) lets you choose photos from your library to use in the app."
        case .photoLibraryAdd: return "\(app) saves photos you create to your photo library."
        case .locationWhenInUse: return "\(app) uses your location while the app is open to show nearby places and distances."
        case .locationAlways: return "\(app) uses your location in the background to keep location-based features up to date."
        case .contacts: return "\(app) uses your contacts to find and connect with people you choose."
        case .calendars: return "\(app) uses your calendar to show and add events you request."
        case .reminders: return "\(app) uses your reminders to show and add tasks you request."
        case .health: return "\(app) reads and writes the health data you choose to track in the app."
        case .bluetooth: return "\(app) uses Bluetooth to connect to nearby devices and accessories you choose."
        case .motion: return "\(app) uses motion and fitness data to track activity and movement."
        case .speech: return "\(app) uses speech recognition to turn your voice into text."
        case .faceID: return "\(app) uses Face ID to authenticate you and protect your data."
        case .tracking: return "\(app) uses your advertising identifier to measure and personalize ads as you choose."
        case .localNetwork: return "\(app) uses the local network to find and connect to devices and services on your Wi-Fi."
        case .siri: return "\(app) uses Siri to run shortcuts and actions you ask for."
        case .nfc: return "\(app) uses NFC to scan tags and interact with nearby devices you choose."
        case .homeKit: return "\(app) uses HomeKit to control smart home accessories you choose."
        case .appleMusic: return "\(app) uses your Apple Music and media library to play music you choose."
        case .calendarsWriteOnly: return "\(app) adds events to your calendar when you choose."
        case .healthClinical: return "\(app) reads the clinical health records you choose to share."
        case .focusStatus: return "\(app) uses your Focus status to respect your availability."
        case .financialData: return "\(app) uses your financial data for the features you choose."
        case .nearbyInteraction: return "\(app) uses nearby interaction to find and connect with supported devices near you."
        case .sensorKit: return "\(app) uses research sensor data for the study features you choose."
        case .voIP: return "\(app) receives internet calls and keeps you reachable over VoIP."
        case .criticalMessaging: return "\(app) sends critical emergency alerts you allow."
        case .fallDetection: return "\(app) uses fall detection to alert you and your contacts when a fall is detected."
        case .identity: return "\(app) uses device identity and attestation to protect your account."
        case .videoSubscriberAccount: return "\(app) uses your TV provider sign-in to unlock the video content you request."
        case .gkFriendList: return "\(app) uses your Game Center friend list to connect you with friends."
        case .locationTemporary: return "\(app) requests precise location temporarily for the feature you choose."
        case .notifications: return "\(app) sends notifications you allow for reminders and updates."
        }
    }

    /// Short implementation instruction for the coding agent.
    var implementationHint: String {
        switch self {
        case .camera: return "Request camera access at point of use with AVCaptureDevice.requestAccess(for: .video) and handle denied/restricted with a clear message and Settings button."
        case .microphone: return "Request microphone access with AVAudioApplication.requestRecordPermission (iOS 17+) or AVAudioSession.requestRecordPermission and handle denial."
        case .photoLibrary: return "Prefer SwiftUI PhotosPicker for picking photos (no prompt needed); if broader library access is truly needed, call PHPhotoLibrary.requestAuthorization(for: .readWrite)."
        case .photoLibraryAdd: return "Request add-only access with PHPhotoLibrary.requestAuthorization(for: .addOnly) before saving images."
        case .locationWhenInUse: return "Use CLLocationManager and call requestWhenInUseAuthorization(), then start location updates only after authorization; show authorization status and a Settings fallback."
        case .locationAlways: return "Use CLLocationManager, requestWhenInUseAuthorization() first and requestAlwaysAuthorization() only when background location is truly needed; include the Always And When In Use key."
        case .contacts: return "Request contacts access with CNContactStore().requestAccess(for: .contacts) and handle denial."
        case .calendars: return "Request calendar access with EKEventStore().requestFullAccessToEvents() (iOS 17+) and handle denial."
        case .reminders: return "Request reminders access with EKEventStore().requestFullAccessToReminders() (iOS 17+) and handle denial."
        case .health: return "Request HealthKit authorization with HKHealthStore().requestAuthorization(toShare:read:) for only the types used and handle unavailable HealthKit gracefully."
        case .bluetooth: return "Use CoreBluetooth CBCentralManager (it triggers the Bluetooth prompt); handle poweredOff/unauthorized states without crashing."
        case .motion: return "Use CoreMotion (CMPedometer/CMMotionActivityManager) and check authorization status before starting updates."
        case .speech: return "Request speech recognition with SFSpeechRecognizer.requestAuthorization and microphone access if recording audio."
        case .faceID: return "Use LocalAuthentication LAContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics) with a passcode fallback; never implement your own biometric prompt."
        case .tracking: return "Request tracking permission with ATTrackingManager.requestTrackingAuthorization before accessing IDFA; continue gracefully if denied."
        case .localNetwork: return "Use Network.framework NWBrowser/Bonjour (it triggers the local-network prompt); explain denial clearly."
        case .siri: return "Request Siri authorization with INPreferences.requestSiriAuthorization and handle denial."
        case .nfc: return "Use CoreNFC NFCNDEFReaderSession; include NFCReaderUsageDescription and handle unsupported devices."
        case .homeKit: return "Request HomeKit access with HMHomeManager (it triggers the prompt); handle denied/restricted gracefully."
        case .appleMusic: return "Request media library access with MPMediaLibrary.requestAuthorization and handle denial."
        case .calendarsWriteOnly: return "Use EKEventStore.requestWriteOnlyAccessToEvents() and handle denial."
        case .healthClinical: return "Request clinical health record access with HKHealthStore().requestAuthorization(toShare: [], read: [HKClinicalType(.allergyRecord)]) and handle unavailable data."
        case .focusStatus: return "Use Intents' INFocusStatusCenter/Focus status APIs and respect authorization; handle unavailable status."
        case .financialData: return "Only access financial data through the proper Apple financial/Wallet APIs you actually need; explain why and handle denial."
        case .nearbyInteraction: return "Use NearbyInteraction NISession with NINearbyPeerConfiguration; it triggers the prompt; handle unsupported devices."
        case .sensorKit: return "Use SensorKit SRSensorReader for the requested sensor; request authorization and handle unavailable/denied."
        case .voIP: return "Use PushKit PKPushRegistry with a VoIP topic and CallKit; VoIP pushes require the VoIP usage key and server support."
        case .criticalMessaging: return "Request critical alert entitlement/authorization via UNUserNotificationCenter; handle denied/unsupported."
        case .fallDetection: return "Use CMFallDetectionManager with CoreMotion; handle unsupported devices."
        case .identity: return "Use DeviceCheck/DCAppAttestService for attestation; handle unsupported devices."
        case .videoSubscriberAccount: return "Use VSAccountManager to request TV provider authentication; handle denial."
        case .gkFriendList: return "Use GameKit GKLocalPlayer authentication and friend features; handle unauthenticated state."
        case .locationTemporary: return "Call CLLocationManager.requestTemporaryFullAccuracyAuthorization(withPurposeKey:) with a purpose key dictionary in Info.plist; handle denial."
        case .notifications: return "Request notification authorization with UNUserNotificationCenter.current().requestAuthorization(options:) at the right moment, register categories and handle denial; notifications need no Info.plist key."
        }
    }

    // MARK: - Prompt detection

    private static let patterns: [(AppPermission, String)] = [
        (.camera, #"\b(camera|take (a )?photos?|take pictures?|capture (a )?(photo|image|video)|qr (code )?(scanner|scan)|barcode (scanner|scan)|scan (a )?(qr|barcode|code))\b"#),
        (.microphone, #"\b(microphone|mic\b|record (audio|voice|sound|a memo)|voice memos?|audio record(ing|er)?)\b"#),
        (.photoLibrary, #"\b(photo library|photos library|photos? access|access (to )?(my )?photos|(chooses?|choose|picks?|pick|selects?|select|imports?|import|browses?|browse|uses?|use) (a )?(photos?|images?)( from)?|pick (a )?photos?|photo picker|library photos?)\b"#),
        (.photoLibraryAdd, #"\b(saves? (to|into|in) (the )?photos?|saves? (a )?photos?|exports? (to )?photos?|(saves?|save|exports?|export) (them|it|photos?|images?) to (the )?photos?|saves? (the )?image to photos)\b"#),
        (.locationWhenInUse, #"\b(location|gps\b|nearby|near me|current position|current location|geolocat(e|ion)|coordinates|distance from|map view|weather (at|for) (my|current) location)\b"#),
        (.locationAlways, #"\b(background location|location always|always location|location tracking|track (my )?location|geofenc(e|ing)|region monitoring|background gps)\b"#),
        (.contacts, #"\b(contacts?|address book)\b"#),
        (.calendars, #"\b(calendar|calendars|schedule events?|add events?|events? (list|planner)|event planner)\b"#),
        (.reminders, #"\b(reminders?|to-?do reminders?|task reminders?)\b"#),
        (.health, #"\b(health(kit)?|health data|workouts?|heart rate|step count|fitness data|sleep tracking|sleep data)\b"#),
        (.bluetooth, #"\b(bluetooth|ble\b|pair (with )?(a )?(device|watch|sensor|accessory)|heart rate monitor|connected devices?)\b"#),
        (.motion, #"\b(motion|accelerometer|pedometer|step counter|shake (detection|gesture))\b"#),
        (.speech, #"\b(speech recognition|speech-to-text|dictat(e|ion)|live transcription|transcribe (my )?voice|voice to text)\b"#),
        (.faceID, #"\b(face ?id|biometric (auth|login|unlock)|face unlock|unlock with face)\b"#),
        (.tracking, #"\b(ad tracking|app tracking|tracking permission|personalized ads|advertising identifier|idfa|att permission)\b"#),
        (.localNetwork, #"\b(local network|bonjour|discover devices on (the )?(local |wi-?fi )?network|cast to (tv|device)|local server|smart tv)\b"#),
        (.siri, #"\b(siri|voice shortcuts?|app intents?|siri shortcuts?)\b"#),
        (.nfc, #"\b(nfc\b|scan (a )?nfc|nfc tag)\b"#),
        (.homeKit, #"\b(homekit|smart home|home accessories?|control lights)\b"#),
        (.appleMusic, #"\b(apple music|music library|media library|play (my )?music|music player)\b"#),
        (.calendarsWriteOnly, #"\b(add (an )?event to (the )?calendar|write-only calendar|calendar write only)\b"#),
        (.healthClinical, #"\b(health records?|clinical health|clinical records?|medical records?)\b"#),
        (.focusStatus, #"\b(focus status|focus mode|do not disturb status)\b"#),
        (.financialData, #"\b(financial data|bank account information|open banking|financial info)\b"#),
        (.nearbyInteraction, #"\b(nearby interaction|ultra[- ]wideband|uwb\b|directional finding|find my (friends|devices) nearby)\b"#),
        (.sensorKit, #"\b(sensorkit|ambient light sensor|research sensor data)\b"#),
        (.voIP, #"\b(voip|voice over ip|internet calls?|pushkit|internet phone)\b"#),
        (.criticalMessaging, #"\b(critical alerts?|critical messaging|emergency alerts?)\b"#),
        (.fallDetection, #"\b(fall detection|fall alerts?|detect (a )?fall)\b"#),
        (.identity, #"\b(device attestation|app attest|managed device attestation|device identity)\b"#),
        (.videoSubscriberAccount, #"\b(tv provider|video subscriber|sign in with (my )?tv provider)\b"#),
        (.gkFriendList, #"\b(game center friends?|game center friend list|friend list in game center)\b"#),
        (.locationTemporary, #"\b(temporary full accuracy|precise location|full accuracy location)\b"#),
        (.notifications, #"\b(notifications?|push notifications?|local notifications?|remind (me|you|the user)|daily reminders?|alert (me|the user)|reminder notifications?)\b"#),
    ]

    static func detect(in prompt: String) -> [AppPermission] {
        let lower = prompt.lowercased()
        var found: [AppPermission] = []
        var seen = Set<AppPermission>()
        for (permission, pattern) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
            guard regex.firstMatch(in: lower, options: [], range: range) != nil else { continue }
            if seen.insert(permission).inserted { found.append(permission) }
        }
        // Location Always also needs the When In Use key (iOS requires both).
        if found.contains(.locationAlways), !found.contains(.locationWhenInUse) {
            if let index = found.firstIndex(of: .locationAlways) {
                found.insert(.locationWhenInUse, at: index)
            }
        }
        // Keep a stable canonical order regardless of prompt wording.
        return AppPermission.allCases.filter { found.contains($0) }
    }

    /// Union of manually selected permissions (UI) and permissions detected in
    /// the prompt, in canonical order.
    static func combined(selected: Set<AppPermission>, prompt: String) -> [AppPermission] {
        let detected = detect(in: prompt)
        return allCases.filter { selected.contains($0) || detected.contains($0) }
    }

    /// YAML/build-setting lines appended to the generated project.yml. Each key
    /// becomes an Info.plist usage description through GENERATE_INFOPLIST_FILE.
    static func projectYMLSettings(appName: String, permissions: [AppPermission]) -> [String] {
        var lines: [String] = []
        var seen = Set<String>()
        for permission in permissions {
            for key in permission.infoPlistKeys where seen.insert(key).inserted {
                let value = permission.purpose(appName: appName).replacingOccurrences(of: "\"", with: "\\\"")
                lines.append("        INFOPLIST_KEY_\(key): \"\(value)\"")
            }
        }
        return lines
    }

    /// Adds any missing usage-description settings to an existing project.yml
    /// (for Edit with AI on an existing project), returning the updated YAML.
    static func addingProjectYMLSettings(_ yml: String, appName: String, permissions: [AppPermission]) -> String {
        let additions = projectYMLSettings(appName: appName, permissions: permissions).filter { line in
            guard let key = line.split(separator: ":").first.map(String.init)?.trimmingCharacters(in: .whitespaces) else { return false }
            return !yml.contains("\(key):")
        }
        guard !additions.isEmpty else { return yml }
        var lines = yml.components(separatedBy: "\n")
        let insertAfter: Int
        if let last = lines.lastIndex(where: { $0.contains("INFOPLIST_KEY_") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }) {
            insertAfter = last
        } else if let generated = lines.firstIndex(where: { $0.contains("GENERATE_INFOPLIST_FILE") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }) {
            insertAfter = generated
        } else {
            return yml
        }
        // Match the indentation of the surrounding settings block. Generated
        // projects put these keys at 8 spaces (target-level settings), while
        // pulled repositories often use 4 spaces under their global settings.
        // Inserting 8-space lines into a 4-space block breaks the YAML parser.
        let indent = String(lines[insertAfter].prefix(while: { $0 == " " || $0 == "\t" }))
        let reindented = additions.map { indent + $0.trimmingCharacters(in: .whitespaces) }
        lines.insert(contentsOf: reindented, at: insertAfter + 1)
        return lines.joined(separator: "\n")
    }

    /// Prompt section added to the coding agent's system prompt when the user
    /// asked for permission-backed features.
    /// Plain instruction appended to the user prompt when permissions are
    /// selected in the app so the model sees them directly in the prompt text.
    static func promptSection(for permissions: [AppPermission]) -> String {
        guard !permissions.isEmpty else { return "" }
        let names = permissions.map(\.displayName).joined(separator: ", ")
        var text = "\n\nPermissions selected to implement: \(names)."
        for permission in permissions {
            let keys = permission.infoPlistKeys
            if keys.isEmpty {
                text += "\n- \(permission.displayName): \(permission.implementationHint)"
            } else {
                text += "\n- \(permission.displayName): \(permission.implementationHint) (Info.plist keys: \(keys.joined(separator: ", ")))."
            }
        }
        text += "\nImplement these real iOS permission requests, handle denial gracefully, and do not add other permissions."
        return text
    }

    static func agentSection(for permissions: [AppPermission], appName: String) -> String? {
        guard !permissions.isEmpty else { return nil }
        let plistKeys = permissions.flatMap { permission in
            permission.infoPlistKeys.map { key in "\(key)=\"\(permission.purpose(appName: appName))\"" }
        }
        var text = """

        Permissions requested by the user prompt (implement these capabilities; permissions are allowed only for what is listed here):
        """
        for permission in permissions {
            let keyNote = permission.infoPlistKeys.isEmpty ? "no Info.plist key is required" : "Info.plist key(s) \(permission.infoPlistKeys.joined(separator: ", ")) already added"
            text += "\n        - \(permission.displayName): \(permission.implementationHint) (\(keyNote).)"
        }
        if !plistKeys.isEmpty {
            text += "\n        Usage descriptions already added to project.yml: " + plistKeys.joined(separator: "; ") + "."
        }
        text += "\n        Never claim access or fake a permission prompt; call the real iOS API, handle notDetermined/authorized/denied/restricted cleanly, and offer a Settings link (UIApplication.openSettingsURLString) when denied. Keep all other permissions unused."
        return text
    }


    // MARK: - Project inspection (source API usage + declared Info.plist keys)

    private static let sourcePatterns: [(AppPermission, String)] = [
        (.camera, #"\bAVCaptureDevice\b|\bAVCaptureSession\b|UIImagePickerController\.SourceType\.camera|\.camera\b"#),
        (.microphone, #"\bAVAudioApplication\b|\bAVAudioRecorder\b|requestRecordPermission|AVAudioSession.*record"#),
        (.photoLibrary, #"\bPHPhotoLibrary\b|\bPhotosPicker\b|\bPHPickerViewController\b|UIImagePickerController\.SourceType\.photoLibrary"#),
        (.photoLibraryAdd, #"PHPhotoLibrary\.shared\(\)\.performChanges|PHAssetChangeRequest\.creationRequestForAsset|PHAssetResourceCreationOptions"#),
        (.locationWhenInUse, #"\bCLLocationManager\b|\bCLLocationManagerDelegate\b"#),
        (.locationAlways, #"requestAlwaysAuthorization|allowsBackgroundLocationUpdates|startMonitoringSignificantLocationChanges"#),
        (.locationTemporary, #"requestTemporaryFullAccuracyAuthorization"#),
        (.contacts, #"\bCNContactStore\b|\bCNContactPickerViewController\b|\bCNContactsUI\b"#),
        (.calendars, #"EKEventStore|requestFullAccessToEvents|requestAccess\(to: \.event|EKEntityType\.event"#),
        (.calendarsWriteOnly, #"requestWriteOnlyAccessToEvents"#),
        (.reminders, #"EKReminder|requestFullAccessToReminders|requestAccess\(to: \.reminder|EKEntityType\.reminder"#),
        (.health, #"\bHKHealthStore\b|\bHKQuantityType\b|\bHKWorkout\b|\bHKObjectType\b"#),
        (.healthClinical, #"\bHKClinicalRecord\b|\bHKClinicalType\b"#),
        (.bluetooth, #"\bCBCentralManager\b|\bCBPeripheralManager\b|\bCBPeripheral\b"#),
        (.motion, #"\bCMMotionActivityManager\b|\bCMPedometer\b|\bCMMotionManager\b|\bCMDeviceMotion\b"#),
        (.speech, #"\bSFSpeechRecognizer\b|\bSFSpeechAudioBufferRecognitionRequest\b"#),
        (.faceID, #"\bLAContext\b|evaluatePolicy\(""#),
        (.tracking, #"\bATTrackingManager\b"#),
        (.localNetwork, #"\bNWBrowser\b|\bNetService\b|\bNWListener\b|NWConnection.*bonjour"#),
        (.siri, #"requestSiriAuthorization|\bINPreferences\b|\bINIntent\b"#),
        (.nfc, #"\bNFCNDEFReaderSession\b|\bNFCNDEFReader\b|\bNFCTagReaderSession\b"#),
        (.homeKit, #"\bHMHomeManager\b|\bHMHome\b"#),
        (.appleMusic, #"\bMPMediaLibrary\b|\bMPMusicPlayerController\b|\bMPMediaQuery\b"#),
        (.nearbyInteraction, #"\bNISession\b|\bNINearbyPeerConfiguration\b"#),
        (.focusStatus, #"\bINFOCUSStatus\b|\bFocusStatusCenter\b|INShareFocusStatusIntent"#),
        (.financialData, #"\bPKPassLibrary\b|\bPKPaymentAuthorizationController\b"#),
        (.sensorKit, #"\bSRSensorReader\b|\bSensorKit\b"#),
        (.voIP, #"\bPKPushRegistry\b|\bCXProvider\b"#),
        (.criticalMessaging, #"criticalAlert|interruptionLevel\s*=\s*\.critical"#),
        (.fallDetection, #"\bCMFallDetectionManager\b"#),
        (.identity, #"\bDCAppAttestService\b|\bDCDevice\b"#),
        (.videoSubscriberAccount, #"\bVSAccountManager\b"#),
        (.gkFriendList, #"\bGKLocalPlayer\b|\bGKAccessPoint\b"#),
        (.notifications, #"\bUNUserNotificationCenter\b|\bUNMutableNotificationContent\b"#),
    ]

    /// Detects permissions used by source code (for generated or existing apps).
    static func requiredPermissions(inSource text: String) -> [AppPermission] {
        var found: [AppPermission] = []
        for permission in allCases {
            guard let pattern = sourcePatterns.first(where: { $0.0 == permission })?.1,
                  let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if regex.firstMatch(in: text, options: [], range: range) != nil { found.append(permission) }
        }
        if found.contains(.locationAlways), !found.contains(.locationWhenInUse) {
            found.append(.locationWhenInUse)
            found = allCases.filter { found.contains($0) }
        }
        return allCases.filter { found.contains($0) }
    }

    /// Permissions already declared in the project's project.yml/Info.plist
    /// (for pre-selecting the selector when editing an existing project).
    static func declaredPermissions(inProject folder: URL, fileManager: FileManager = .default) -> Set<AppPermission> {
        let report = inspectProject(folder: folder, fileManager: fileManager)
        var found = Set<AppPermission>()
        for permission in allCases where !permission.infoPlistKeys.isEmpty {
            if permission == .locationAlways {
                if report.declaredKeys.contains("NSLocationAlwaysAndWhenInUseUsageDescription") {
                    found.insert(permission)
                }
            } else if permission.infoPlistKeys.contains(where: { report.declaredKeys.contains($0) }) {
                found.insert(permission)
            }
        }
        return found
    }

    struct ProjectPermissionReport {
        let required: [AppPermission]
        let declaredKeys: Set<String>
        let missing: [AppPermission]
        let swiftFileCount: Int

        var summary: String {
            let req = required.isEmpty ? "none" : required.map(\.displayName).joined(separator: ", ")
            let miss = missing.isEmpty ? "none" : missing.map(\.displayName).joined(separator: ", ")
            return "Permissions used by source (\(swiftFileCount) Swift files): \(req)\nDeclared Info.plist keys: \(declaredKeys.sorted().joined(separator: ", "))\nMissing Info.plist keys for: \(miss)"
        }
    }

    /// Inspects an existing project folder: scans .swift files for protected
    /// APIs and reads declared usage keys from project.yml and Info.plist.
    static func inspectProject(folder: URL, fileManager: FileManager = .default) -> ProjectPermissionReport {
        let skipped: Set<String> = ["build", ".build", ".build-release", "DerivedData", "Pods", ".git", "xcuserdata", ".iosbuildassistant-backups"]
        var swiftSources = ""
        var fileCount = 0
        if let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                if values?.isDirectory == true {
                    if skipped.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                    continue
                }
                guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                fileCount += 1
                swiftSources += "\n" + text
            }
        }
        let required = requiredPermissions(inSource: swiftSources)
        var declared = Set<String>()
        let declaredPattern = #"(?:INFOPLIST_KEY_)?(NS[A-Za-z0-9]+UsageDescription|NFCReaderUsageDescription)\b"#
        if let regex = try? NSRegularExpression(pattern: declaredPattern) {
            let candidates = [
                folder.appendingPathComponent("project.yml"),
                folder.appendingPathComponent("Info.plist"),
            ]
            for url in candidates {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                for match in regex.matches(in: text, options: [], range: range) {
                    if let swiftRange = Range(match.range(at: 1), in: text) {
                        declared.insert(String(text[swiftRange]))
                    }
                }
            }
        }
        // Also look for source Info.plist inside the app source tree.
        if let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator where url.lastPathComponent == "Info.plist" {
                guard let text = try? String(contentsOf: url, encoding: .utf8), let regex = try? NSRegularExpression(pattern: declaredPattern) else { continue }
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                for match in regex.matches(in: text, options: [], range: range) {
                    if let swiftRange = Range(match.range(at: 1), in: text) { declared.insert(String(text[swiftRange])) }
                }
            }
        }
        let missing = required.filter { permission in
            !permission.infoPlistKeys.isEmpty && permission.infoPlistKeys.contains { !declared.contains($0) }
        }
        return ProjectPermissionReport(required: required, declaredKeys: declared, missing: missing, swiftFileCount: fileCount)
    }
}


/// Persists the user's manually selected permissions in the settings SQLite
/// database (`project.permissions.selected.v1`). The New Project autosave/draft
/// stores the same selection; generated Info.plist keys are stored in project.yml
/// and in the project_files table.
enum AppPermissionSelectionStore {
    static let storageKey = "project.permissions.selected.v1"

    static func load() -> Set<AppPermission> {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let raw = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(raw.compactMap { AppPermission(rawValue: $0) })
    }

    @discardableResult
    static func save(_ selected: Set<AppPermission>) -> Bool {
        let raw = selected.map(\.rawValue).sorted()
        guard let data = try? JSONEncoder().encode(raw) else { return false }
        return SettingsDatabase.set(data, forKey: storageKey)
    }
}

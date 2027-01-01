import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testappleCapabilitiesServicesIssue13() async {
    // MARK: Apple Capabilities & Services (issue 13)
    check(AppleCapability.allCases.count == 14, "AppleCapability defines all entitlement, extension and privacy services")
    check(AppleCapability.serviceCases.count == 9 && AppleCapability.privacyCases.count == 5, "capability catalog separates services from the five privacy services")
    check(AppleCapability.iCloud.entitlementKeys == ["com.apple.developer.ubiquity-kvstore-identifier"], "iCloud metadata lists only the key-value entitlement so no CloudKit container is requested")
    check(AppleCapability.pushNotifications.entitlementKeys == ["aps-environment", "com.apple.developer.aps-environment"], "Push Notifications metadata lists both aps-environment keys from the latest Xcode capability definition")
    check(AppleCapability.appGroups.entitlementKeys == ["com.apple.security.application-groups"] && AppleCapability.signInWithApple.entitlementKeys == ["com.apple.developer.applesignin"], "App Groups and Sign in with Apple entitlement metadata is correct")
    check(AppleCapability.healthKit.entitlementKeys == ["com.apple.developer.healthkit"] && AppleCapability.healthKit.infoPlistKeys.contains("NSHealthShareUsageDescription") && AppleCapability.healthKit.infoPlistKeys.contains("NSHealthUpdateUsageDescription"), "HealthKit metadata includes entitlement and both health usage descriptions")
    check(AppleCapability.associatedDomains.entitlementKeys == ["com.apple.developer.associated-domains"] && AppleCapability.inAppPurchase.entitlementKeys.isEmpty, "Associated Domains metadata lists its entitlement key and StoreKit correctly needs no entitlement")
    check(AppleCapability.widgets.requiresWidgetExtension && AppleCapability.liveActivities.requiresWidgetExtension, "Widgets and Live Activities declare the WidgetKit extension target rule")
    check(AppleCapability.liveActivities.infoPlistKeys == ["NSSupportsLiveActivities"], "Live Activities adds NSSupportsLiveActivities to Info.plist")
    check(AppleCapability.camera.infoPlistKeys == ["NSCameraUsageDescription"] && AppleCapability.photoLibrary.infoPlistKeys == ["NSPhotoLibraryUsageDescription"] && AppleCapability.location.infoPlistKeys == ["NSLocationWhenInUseUsageDescription"] && AppleCapability.faceID.infoPlistKeys == ["NSFaceIDUsageDescription"] && AppleCapability.notifications.infoPlistKeys.isEmpty, "privacy capability metadata maps to the correct Info.plist keys")
    let extraSigningCaps = Set(AppleCapability.serviceCases.filter(\.requiresExtraSigning).map(\.rawValue))
    check(extraSigningCaps == Set(["iCloud", "pushNotifications", "appGroups", "signInWithApple", "healthKit", "associatedDomains", "widgets", "liveActivities"]), "extra signing covers every entitlement-backed service plus Widgets and Live Activities")
    check(!AppleCapability.inAppPurchase.requiresExtraSigning && AppleCapability.privacyCases.allSatisfy { !$0.requiresExtraSigning }, "StoreKit / In-App Purchase and privacy permissions need no extra signing")
    let liveExpanded = AppleCapability.expanded(selected: [.liveActivities])
    check(liveExpanded.contains(.widgets) && liveExpanded.contains(.liveActivities), "selecting Live Activities implies the WidgetKit extension")
    let effectiveCaps = AppleCapability.effective(selected: [.iCloud], permissions: [.camera, .photoLibrary, .locationWhenInUse, .notifications, .faceID])
    check(effectiveCaps.contains(.iCloud) && effectiveCaps.contains(.camera) && effectiveCaps.contains(.photoLibrary) && effectiveCaps.contains(.location) && effectiveCaps.contains(.notifications) && effectiveCaps.contains(.faceID), "effective capabilities include privacy services selected through permissions")
    let capabilityPermissions = AppleCapability.requiredPermissions(for: [.healthKit, .camera, .faceID])
    check(capabilityPermissions.contains(.health) && capabilityPermissions.contains(.camera) && capabilityPermissions.contains(.faceID), "HealthKit and privacy capabilities imply their AppPermission entries")
    let entitlementDict = AppleCapability.entitlementDictionary(for: [.iCloud, .pushNotifications, .appGroups, .signInWithApple, .healthKit, .associatedDomains, .inAppPurchase], bundleID: "com.example.CapApp", organization: "com.example")
    check(entitlementDict["com.apple.developer.icloud-services"] == nil && entitlementDict["com.apple.developer.icloud-container-identifiers"] == nil, "iCloud entitlement dictionary requests no CloudKit container that automatic signing cannot create")
    check((entitlementDict["com.apple.developer.ubiquity-kvstore-identifier"] as? String) == "$(TeamIdentifierPrefix)$(CFBundleIdentifier)", "iCloud key-value entitlement uses the team prefix and bundle identifier")
    check((entitlementDict["aps-environment"] as? String) == "development" && (entitlementDict["com.apple.developer.aps-environment"] as? String) == "development", "Push Notifications entitlements use development for both aps-environment keys")
    check((entitlementDict["com.apple.security.application-groups"] as? [String]) == ["group.com.example.CapApp"], "App Groups entitlement uses group.<bundleID>")
    check((entitlementDict["com.apple.developer.applesignin"] as? [String]) == ["Default"], "Sign in with Apple entitlement dictionary contains Default")
    check((entitlementDict["com.apple.developer.healthkit"] as? Bool) == true, "HealthKit entitlement is enabled as a Boolean")
    check((entitlementDict["com.apple.developer.associated-domains"] as? [String])?.first?.hasPrefix("applinks:") == true, "Associated Domains entitlement contains an applinks placeholder")
    check(entitlementDict["com.apple.developer.in-app-payments"] == nil, "StoreKit does not write the Apple Pay in-app-payments entitlement")
    let widgetEnts = AppleCapability.widgetEntitlementDictionary(for: [.appGroups, .widgets], bundleID: "com.example.CapApp")
    check((widgetEnts["com.apple.security.application-groups"] as? [String]) == ["group.com.example.CapApp"], "WidgetKit extension inherits the shared App Group entitlement")
    check(AppleCapability.widgetEntitlementDictionary(for: [.widgets], bundleID: "com.example.CapApp").isEmpty, "WidgetKit extension has no entitlements unless App Groups is selected")
    let liveLines = AppleCapability.projectYMLSettingsLines(for: [.liveActivities], appName: "CapApp")
    check(liveLines == ["        INFOPLIST_KEY_NSSupportsLiveActivities: YES"], "Live Activities writes an unquoted YES Info.plist setting")
    let healthLines = AppleCapability.projectYMLSettingsLines(for: [.healthKit], appName: "CapApp")
    check(healthLines.count == 2 && healthLines.allSatisfy { $0.contains("NSHealth") && $0.contains("CapApp") }, "HealthKit writes both Health usage descriptions with the app name")
    let promptCaps = AppleCapability.promptSection(for: [.iCloud, .widgets], appName: "CapApp")
    check(promptCaps.contains("This app must integrate the following Apple capabilities and services") && promptCaps.contains("NSUbiquitousKeyValueStore") && promptCaps.contains("CapAppWidget") && promptCaps.contains("com.apple.developer.ubiquity-kvstore-identifier") && promptCaps.contains("Capabilities/"), "capability prompt section uses a clear sentence and tells the AI the configured key-value entitlement, widget target and starter code")
    check(!promptCaps.contains("CKContainer") || promptCaps.contains("do not create a CKContainer"), "iCloud prompt guidance steers the AI to key-value sync instead of creating a CloudKit container")
    let agentCaps = AppleCapability.agentSection(for: [.signInWithApple, .widgets], appName: "CapApp") ?? ""
    check(agentCaps.contains("Sign in with Apple") && agentCaps.contains("WidgetCenter.shared.reloadAllTimelines"), "capability agent section explains native integration and widget refresh rules")
    check(AppleCapability.widgetTargetName(for: "CapApp") == "CapAppWidget" && AppleCapability.widgetBundleIdentifier(for: "com.example.CapApp") == "com.example.CapApp.widget", "widget target name and bundle identifier metadata are correct")
    do {
        let plistData = try AppleCapability.entitlementPlistData(entitlementDict)
        let parsed = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
        check(parsed?["aps-environment"] as? String == "development" && parsed?["com.apple.developer.healthkit"] as? Bool == true, "entitlement plist XML serializes entitlement values correctly")
    } catch {
        check(false, "entitlement plist serialization failed: \(error.localizedDescription)")
    }
    // Selected capabilities are saved in the owner-only settings SQLite DB.
    AppleCapabilitySelectionStore.clear()
    check(AppleCapabilitySelectionStore.load().isEmpty, "capability selection starts empty after clear")
    let selectedForDB: Set<AppleCapability> = [.iCloud, .appGroups, .liveActivities, .widgets, .camera]
    check(AppleCapabilitySelectionStore.save(selectedForDB), "capability selection saves to settings.sqlite3")
    check(SettingsDatabase.data(forKey: "project.capabilities.selected.v1") != nil, "used capabilities are stored under project.capabilities.selected.v1 in the settings table")
    check(AppleCapabilitySelectionStore.load() == selectedForDB, "used capabilities reload from settings.sqlite3")
    AppleCapabilitySelectionStore.clear()
    check(AppleCapabilitySelectionStore.load().isEmpty && !SettingsDatabase.contains(key: "project.capabilities.selected.v1"), "clearing capabilities removes the SQLite setting")

    // Existing projects: detect configured capabilities from entitlements,
    // project.yml and the generated Capabilities manifest (Edit with AI).
    let detectRoot = fm.temporaryDirectory.appendingPathComponent("iosba-cap-detect-\(UUID().uuidString)", isDirectory: true)
    let detectApp = detectRoot.appendingPathComponent("Detect", isDirectory: true)
    try? fm.createDirectory(at: detectApp, withIntermediateDirectories: true)
    let detectEntitlements: [String: Any] = [
        "com.apple.developer.icloud-services": ["CloudKit"],
        "com.apple.security.application-groups": ["group.com.example.Detect"],
        "com.apple.developer.applesignin": ["Default"],
    ]
    if let data = try? AppleCapability.entitlementPlistData(detectEntitlements) {
        try? data.write(to: detectApp.appendingPathComponent("Detect.entitlements"))
    }
    let detectYML = """
    name: Detect
    targets:
      Detect:
        type: application
        platform: iOS
        settings:
          base:
            CODE_SIGN_ENTITLEMENTS: Detect/Detect.entitlements
            INFOPLIST_KEY_NSSupportsLiveActivities: YES
            INFOPLIST_KEY_NSHealthShareUsageDescription: "Detect reads health data you choose."
    """
    try? detectYML.write(to: detectRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
    let detected = AppleCapability.declaredCapabilities(inProject: detectRoot)
    check(detected.contains(.iCloud) && detected.contains(.appGroups) && detected.contains(.signInWithApple), "declared capabilities detects entitlement plist keys")
    check(detected.contains(.liveActivities) && detected.contains(.widgets), "declared capabilities detects Live Activities and implies Widgets")
    check(detected.contains(.healthKit), "declared capabilities detects HealthKit Info.plist keys")
    check(!detected.contains(.pushNotifications) && !detected.contains(.camera) && !detected.contains(.associatedDomains), "declared capabilities does not invent unconfigured capabilities")
    try? fm.removeItem(at: detectRoot)

    // iOS 26 app icon appearances: Light (opaque App Store icon), Dark and
    // Tinted (color) variants, declared in Contents.json exactly like Xcode's
    // Single Size AppIcon template.
    let defaultIconURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("App/Resources/DefaultAppIcon.png")
    if let defaultLight = try? Data(contentsOf: defaultIconURL),
       let appearanceSet = try? AppIconGenerator.appearanceSet(for: defaultLight) {
        check(appearanceSet.light == defaultLight && AppIconGenerator.isUsableIconPNG(appearanceSet.light), "standard app icon stays an opaque 1024×1024 Light icon")
        check(AppIconGenerator.isUsableAppearanceVariantPNG(appearanceSet.dark) && AppIconGenerator.isUsableAppearanceVariantPNG(appearanceSet.tinted), "standard app icon generates 1024×1024 Dark and Tinted PNG variants")
        check(appearanceSet.dark != defaultLight && appearanceSet.tinted != defaultLight && appearanceSet.dark != appearanceSet.tinted, "Dark, Light and Tinted icon appearance data are distinct")
        let contents = AppIconGenerator.appIconSetContentsJSON()

        // Icon generator prompt/endpoint diagnostics: description-first prompt,
        // no app name (avoids rendered text), truthful free model, keyed Flux.
        let testIconPrompt = AppIconGenerator.iconPrompt(for: "a smiling blue robot holding a book, flat vector", appName: "HalloApp")
        check(AgentWorkspaceToolSettings.defaultMaxRounds == 32 && AgentWorkspaceToolSettings.minimumMaxRounds == 4 && AgentWorkspaceToolSettings.maximumMaxRounds == 200, "workspace tool rounds setting defaults to 32 with a 4–200 range")
        AgentWorkspaceToolSettings.maxRounds = 64
        check(AgentWorkspaceToolSettings.maxRounds == 64, "workspace tool rounds setting persists a custom value in SQLite")
        AgentWorkspaceToolSettings.maxRounds = 1
        check(AgentWorkspaceToolSettings.maxRounds == 4, "workspace tool rounds setting clamps values below the minimum")
        AgentWorkspaceToolSettings.maxRounds = 9999
        check(AgentWorkspaceToolSettings.maxRounds == 200, "workspace tool rounds setting clamps values above the maximum")
        AgentWorkspaceToolSettings.maxRounds = AgentWorkspaceToolSettings.defaultMaxRounds
        check(AgentWorkspaceToolSettings.maxRounds == 32, "workspace tool rounds setting resets to the default")
        check(testIconPrompt.hasPrefix("App icon illustration of a smiling blue robot holding a book, flat vector") && !testIconPrompt.contains("HalloApp") && testIconPrompt.contains("no text") && testIconPrompt.contains("no watermark"), "icon prompt puts the requested subject first without app-name text contamination")
        if let freeIconURL = try? AppIconGenerator.requestURL(for: "red apple icon", seed: 7),
           let fluxIconURL = try? AppIconGenerator.authenticatedRequestURL(for: "red apple icon", seed: 7) {
            check(freeIconURL.host == "image.pollinations.ai" && freeIconURL.absoluteString.contains("model=sana") && freeIconURL.absoluteString.contains("width=1024") && freeIconURL.absoluteString.contains("seed=7"), "keyless icon URL requests the real free Sana model at 1024×1024")
            check(fluxIconURL.host == "gen.pollinations.ai" && fluxIconURL.path.hasPrefix("/image/") && fluxIconURL.absoluteString.contains("model=flux"), "keyed Pollinations icon URL uses the Flux endpoint")
        } else {
            check(false, "icon request URLs build for free and authenticated Pollinations endpoints")
        }
        let hordeBody = AppIconGenerator.aiHordePayload(prompt: "icon")
        let hordeParams = hordeBody["params"] as? [String: Any]
        let hordeModels = hordeBody["models"] as? [String] ?? []
        check((hordeParams?["width"] as? Int) == 512 && (hordeParams?["height"] as? Int) == 512 && (hordeParams?["steps"] as? Int) == 10 && hordeModels.contains("stable_diffusion"), "anonymous AI Horde request stays within the low-kudos 512×512 budget")
        let iconAuthCounter = RequestCounter()
        MockURLProtocol.handler = { request in
            iconAuthCounter.value += 1
            check(request.url?.host == "gen.pollinations.ai" && request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-icon-key" && request.url?.absoluteString.contains("model=flux") == true, "keyed icon generation sends Bearer auth to Flux endpoint")
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
            return (ok, defaultLight)
        }
        let keyedIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "synthetic-icon-key", geminiKey: "")
        check(iconAuthCounter.value == 1 && keyedIcon?.provider == AppIconGenerator.pollinationsFluxProviderName && keyedIcon.map { AppIconGenerator.isUsableIconPNG($0.pngData) } == true, "saved Pollinations key generates a usable Flux icon")
        MockURLProtocol.handler = { request in
            check(request.url?.host == "image.pollinations.ai" && request.url?.absoluteString.contains("model=sana") == true && request.value(forHTTPHeaderField: "Authorization") == nil, "keyless icon generation stays on the free Sana endpoint without auth")
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
            return (ok, defaultLight)
        }
        let freeIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "")
        check(freeIcon?.provider == AppIconGenerator.pollinationsProviderName && freeIcon.map { AppIconGenerator.isUsableIconPNG($0.pngData) } == true, "keyless icon generation returns a usable normalized icon")

        // Nano Banana (Gemini image model) icon generation (the 1.18.3 feature).
        check(IconGeneratorChoice.allCases.count == 3 && IconGeneratorChoice(rawValue: "nanoBanana") != nil, "icon generator choice offers auto, Nano Banana and Pollinations")
        let geminiRequestBody: [String: Any] = [
            "candidates": [[
                "content": [
                    "parts": [
                        ["text": "Here is your icon."],
                        ["inlineData": ["mimeType": "image/png", "data": defaultLight.base64EncodedString()]]
                    ]
                ]
            ]]
        ]
        let geminiResponseData = (try? JSONSerialization.data(withJSONObject: geminiRequestBody)) ?? Data()
        check(AppIconGenerator.parseGeminiImageResponse(geminiResponseData) == defaultLight, "Gemini image parser extracts the base64 inline image after a text part")
        check(AppIconGenerator.parseGeminiImageResponse(Data("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"no image here\"}]}}]}".utf8)) == nil, "Gemini image parser returns nil for a text-only response")
        check(AppIconGenerator.parseGeminiImageResponse(Data("{\"error\":{\"code\":429,\"message\":\"quota\"}}".utf8)) == nil, "Gemini image parser returns nil for an error payload")
        do {
            let request = try AppIconGenerator.geminiImageRequest(model: "gemini-2.5-flash-image", prompt: "test prompt", apiKey: "synthetic-gemini-key")
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            let config = body?["generationConfig"] as? [String: Any]
            let modalities = config?["responseModalities"] as? [String] ?? []
            check(request.url?.host == "generativelanguage.googleapis.com"
                && request.url?.path == "/v1beta/models/gemini-2.5-flash-image:generateContent"
                && request.value(forHTTPHeaderField: "x-goog-api-key") == "synthetic-gemini-key"
                && request.value(forHTTPHeaderField: "Content-Type") == "application/json"
                && modalities.contains("IMAGE"),
                  "Nano Banana request posts to the Gemini image model with the key in the x-goog-api-key header")
        } catch {
            check(false, "Nano Banana request builds for the Gemini image model")
        }
        let geminiRequestCounter = RequestCounter()
        MockURLProtocol.handler = { request in
            geminiRequestCounter.value += 1
            check(request.url?.host == "generativelanguage.googleapis.com" && request.value(forHTTPHeaderField: "x-goog-api-key") == "synthetic-gemini-key", "Nano Banana generation posts the Gemini key in the header")
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (ok, geminiResponseData)
        }
        let nanoBananaIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "synthetic-gemini-key", generator: .nanoBanana)
        check(geminiRequestCounter.value == 1 && nanoBananaIcon?.provider == AppIconGenerator.nanoBananaProviderName && nanoBananaIcon.map { AppIconGenerator.isUsableIconPNG($0.pngData) } == true, "Nano Banana generates a usable normalized icon from the Gemini response")
        let autoNanoBananaIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "synthetic-gemini-key")
        check(geminiRequestCounter.value == 2 && autoNanoBananaIcon?.provider == AppIconGenerator.nanoBananaProviderName, "auto mode prefers Nano Banana when a Gemini key is saved")
        var nanoBananaWithoutKeyFailed = false
        do {
            _ = try await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "", generator: .nanoBanana)
        } catch {
            nanoBananaWithoutKeyFailed = error.localizedDescription.contains("Google AI Studio key")
        }
        check(nanoBananaWithoutKeyFailed, "Nano Banana without a key explains how to save the free Google AI Studio key")
        MockURLProtocol.handler = { request in
            if request.url?.host == "generativelanguage.googleapis.com" {
                let quota = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (quota, Data("{\"error\":{\"code\":429,\"message\":\"RESOURCE_EXHAUSTED\"}}".utf8))
            }
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
            return (ok, defaultLight)
        }
        let quotaFallbackIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "synthetic-gemini-key", generator: .nanoBanana)
        check(quotaFallbackIcon?.provider == AppIconGenerator.pollinationsProviderName, "exhausted Nano Banana quota falls back to the free Pollinations service")
        MockURLProtocol.handler = nil
        check(contents.contains("\"appearance\" : \"luminosity\"") && contents.contains("\"value\" : \"dark\"") && contents.contains("\"value\" : \"tinted\""), "AppIcon Contents.json declares Dark and Tinted luminosity appearances")
        check(contents.contains(AppIconGenerator.iconFileName) && contents.contains(AppIconGenerator.darkIconFileName) && contents.contains(AppIconGenerator.tintedIconFileName), "AppIcon Contents.json references Light, Dark and Tinted PNG filenames")
    } else {
        check(false, "standard app icon resource App/Resources/DefaultAppIcon.png is readable")
    }
    let appearanceDir = fm.temporaryDirectory.appendingPathComponent("iosba-icon-appearances-\(UUID().uuidString)", isDirectory: true)
    if let defaultLight = try? Data(contentsOf: defaultIconURL) {
        let iconSet = appearanceDir.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
        let written = (try? AppIconGenerator.writeIconSet(lightPNG: defaultLight, to: iconSet)) ?? []
        check(written.contains(AppIconGenerator.darkIconFileName) && written.contains(AppIconGenerator.tintedIconFileName) && written.contains("Contents.json"), "writeIconSet writes Light, Dark, Tinted PNGs and Contents.json")
        let secondPass = (try? AppIconGenerator.writeIconSet(lightPNG: defaultLight, to: iconSet)) ?? ["error"]
        check(secondPass.isEmpty, "writeIconSet is idempotent when the appearance set is already current")
        try? fm.removeItem(at: appearanceDir)
    }
    // Uploaded custom icon: any source image is normalized to the iOS 26+
    // opaque 1024×1024 Light icon and used to derive Dark and Tinted variants.
    if let defaultLight = try? Data(contentsOf: defaultIconURL) {
        do {
            let uploadedLight = try AppIconGenerator.normalizeUploadedIcon(defaultLight)
            check(AppIconGenerator.isUsableIconPNG(uploadedLight) && uploadedLight != Data(), "uploaded icon normalizes to a 1024×1024 opaque PNG")
            let uploadSet = try AppIconGenerator.appearanceSet(for: uploadedLight)
            check(AppIconGenerator.isUsableAppearanceVariantPNG(uploadSet.dark) && AppIconGenerator.isUsableAppearanceVariantPNG(uploadSet.tinted), "uploaded icon derives iOS 26 Dark and Tinted appearance variants")
            check(uploadSet.dark != uploadedLight && uploadSet.tinted != uploadedLight && uploadSet.dark != uploadSet.tinted, "uploaded icon Dark and Tinted variants are distinct from Light")
            let uploadDir = fm.temporaryDirectory.appendingPathComponent("iosba-uploaded-icon-\(UUID().uuidString)", isDirectory: true)
            let uploadIconSet = uploadDir.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
            let uploadWritten = (try? AppIconGenerator.writeIconSet(lightPNG: uploadedLight, to: uploadIconSet)) ?? []
            check(uploadWritten.contains(AppIconGenerator.darkIconFileName) && uploadWritten.contains(AppIconGenerator.tintedIconFileName) && uploadWritten.contains("Contents.json"), "uploaded icon writes iOS 26 Light, Dark, Tinted PNGs and Contents.json")
            let writtenLight = try? Data(contentsOf: uploadIconSet.appendingPathComponent(AppIconGenerator.iconFileName))
            let writtenDark = try? Data(contentsOf: uploadIconSet.appendingPathComponent(AppIconGenerator.darkIconFileName))
            let writtenTinted = try? Data(contentsOf: uploadIconSet.appendingPathComponent(AppIconGenerator.tintedIconFileName))
            check(writtenLight == uploadSet.light && writtenDark == uploadSet.dark && writtenTinted == uploadSet.tinted, "uploaded icon files match the derived iOS 26 appearance set")
            let uploadContents = (try? String(contentsOf: uploadIconSet.appendingPathComponent("Contents.json"), encoding: .utf8)) ?? ""
            check(uploadContents.contains("\"appearance\" : \"luminosity\"") && uploadContents.contains("\"value\" : \"dark\"") && uploadContents.contains("\"value\" : \"tinted\""), "uploaded icon Contents.json declares Dark and Tinted appearances")
            try? fm.removeItem(at: uploadDir)
            do {
                _ = try AppIconGenerator.normalizeUploadedIcon(Data())
                check(false, "empty uploaded icon data is rejected")
            } catch {
                check(true, "empty uploaded icon data is rejected")
            }
            do {
                _ = try AppIconGenerator.normalizeUploadedIcon(Data("not an image".utf8))
                check(false, "unreadable uploaded icon data is rejected")
            } catch {
                check(true, "unreadable uploaded icon data is rejected")
            }
            // Non-square transparent PNG is center-cropped and flattened to an opaque 1024×1024 icon.
            let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let cg = CGContext(data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                cg.setFillColor(CGColor(colorSpace: cs, components: [1, 0.45, 0.1, 1]) ?? CGColor(gray: 1, alpha: 1))
                cg.fill(CGRect(x: 0, y: 0, width: 640, height: 320))
                if let img = cg.makeImage() {
                    let rawMutable = NSMutableData()
                    if let dst = CGImageDestinationCreateWithData(rawMutable, "public.png" as CFString, 1, nil) {
                        CGImageDestinationAddImage(dst, img, nil)
                        CGImageDestinationFinalize(dst)
                        let nonSquareNormalized = try AppIconGenerator.normalizeUploadedIcon(rawMutable as Data)
                        let ns = CGImageSourceCreateWithData(nonSquareNormalized as CFData, nil)
                        let outImage = ns.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                        let isOpaque = outImage.map { info -> Bool in
                            switch info.alphaInfo {
                            case .none, .noneSkipLast, .noneSkipFirst: return true
                            default: return false
                            }
                        } ?? false
                        check(AppIconGenerator.isUsableIconPNG(nonSquareNormalized) && outImage?.width == 1024 && outImage?.height == 1024 && isOpaque, "non-square uploaded image is center-cropped to an opaque 1024×1024 icon")
                    }
                }
            }
            let uploadDraft = ProjectDraft(
                name: "UploadDraft",
                organization: "com.example",
                minimum: "18.0",
                devices: .phone,
                destinationPath: "/tmp",
                generateIcon: true,
                iconPreviewPNG: uploadedLight,
                iconPreviewAppName: "UploadDraft",
                iconPreviewDescription: "Uploaded image: logo.png",
                iconPreviewVariation: 0,
                iconChoice: .accepted,
                iconSource: .upload
            )
            let uploadEncoded = try uploadDraft.encoded()
            let uploadDecoded = try ProjectDraft.decode(uploadEncoded)
            let uploadJSON = String(data: uploadEncoded, encoding: .utf8) ?? ""
            check(uploadDecoded.iconSource == .upload && uploadDecoded.iconChoice == .accepted && uploadDecoded.iconPreviewDescription == "Uploaded image: logo.png" && uploadJSON.contains("\"iconSource\"") && uploadJSON.contains("\"upload\""), "uploaded icon source persists in .iosproject draft encode/decode")
            let signingDraft = ProjectDraft(
                name: "SigningDraft",
                organization: "com.example",
                minimum: "18.0",
                devices: .phone,
                destinationPath: "/tmp",
                capabilities: ["iCloud", "camera"],
                extraSigning: true,
                extraSigningTeam: "ABCDE12345"
            )
            let signingEncoded = try signingDraft.encoded()
            let signingDecoded = try ProjectDraft.decode(signingEncoded)
            let signingJSON = String(data: signingEncoded, encoding: .utf8) ?? ""
            check(signingDecoded.extraSigning == true && signingDecoded.extraSigningTeam == "ABCDE12345" && signingJSON.contains("\"extraSigning\"") && signingJSON.contains("\"extraSigningTeam\""), "extra signing choice and team persist in .iosproject draft encode/decode")
            let legacyJSON = "{\"schemaVersion\":1,\"name\":\"Old\",\"organization\":\"com.example\",\"minimum\":\"18.0\",\"version\":\"0.1.0\",\"devices\":\"iPhone\",\"destinationPath\":\"/tmp\",\"prompt\":\"\",\"iconDescription\":\"\",\"generateIcon\":false,\"capabilities\":[\"iCloud\"]}"
            let legacyDecoded = try ProjectDraft.decode(Data(legacyJSON.utf8))
            check(legacyDecoded.extraSigning == nil && legacyDecoded.extraSigningTeam == nil, "older drafts without extra signing fields still decode")
        } catch {
            check(false, "uploaded icon normalization failed: \(error.localizedDescription)")
        }
    }

    // Reference image attachment (Vision-to-SwiftUI): normalization, resizing,
    // draft round-trip and multimodal request payloads for all API formats.
    if let defaultLight = try? Data(contentsOf: defaultIconURL) {
        do {
            let normalized = try ReferenceImageAttachment.normalized(from: defaultLight, originalName: "reference-shot.png", maxLongestEdge: 512)
            check(normalized.pixelWidth == 512 && normalized.pixelHeight == 512, "reference image is resized to the maximum longest edge")
            check(normalized.mediaType == "image/png" || normalized.mediaType == "image/jpeg", "reference image normalizes to PNG or JPEG")
            check(!normalized.data.isEmpty && normalized.base64 == normalized.data.base64EncodedString(), "reference image keeps normalized data and base64 encoding")
            check(normalized.dataURI.hasPrefix("data:\(normalized.mediaType);base64,"), "reference image builds a data URI for multimodal payloads")
            check(normalized.summary.contains("512×512") && normalized.summary.contains("reference-shot.png") && !normalized.summary.contains(normalized.base64), "reference image summary logs dimensions/format/name without base64")
            check(ReferenceImageAttachment.promptSection.contains("REFERENCE IMAGE") && ReferenceImageAttachment.promptSection.contains("REFERENCE BINARY ANALYSIS"), "reference image prompt section explains visual extraction and cooperation with binary analysis")
            check(!ReferenceImageAttachment.fallbackPrompt.isEmpty && !ReferenceImageAttachment.userPromptNote.isEmpty, "reference image supplies fallback prompt and user note")
            // Edit with AI reference screenshot: default prompt and multimodal payload.
            check(ReferenceImageAttachment.resolvedPrompt("   ", referenceImage: normalized, adapting: true) == ReferenceImageAttachment.adaptFallbackPrompt, "Edit with AI with a screenshot and an empty prompt uses the default visual-polish prompt")
            check(ReferenceImageAttachment.adaptFallbackPrompt.contains("screenshot") && ReferenceImageAttachment.adaptFallbackPrompt.contains("keeping all existing features"), "Edit with AI screenshot default prompt asks for visual polish while keeping existing features")
            check(ReferenceImageAttachment.resolvedPrompt("Make the cards more compact", referenceImage: normalized, adapting: true) == "Make the cards more compact", "Edit with AI keeps a typed change request when a screenshot is attached")
            check(ReferenceImageAttachment.resolvedPrompt("", referenceImage: nil, adapting: true).isEmpty, "Edit with AI without a screenshot and an empty prompt stays empty")
            check(ReferenceImageAttachment.adaptPromptSection.contains("CURRENT APP SCREENSHOT") && ReferenceImageAttachment.adaptPromptSection.contains("Preserve all existing screens") && ReferenceImageAttachment.adaptPromptSection.contains("visual"), "Edit with AI prompt section instructs the model to inspect the screenshot and preserve existing functionality")
            check(!ReferenceImageAttachment.adaptPromptSection.contains("build a working SwiftUI app that resembles the reference design"), "Edit with AI prompt section differs from the create-from-screenshot instructions")
            let adaptAttached = ReferenceImageAttachment.attachedMessages(system: "Existing system prompt", user: "Existing app source files", referenceImage: normalized, adapting: true)
            check(adaptAttached.system.contains("Existing system prompt") && adaptAttached.system.contains("CURRENT APP SCREENSHOT") && !adaptAttached.system.contains("REFERENCE IMAGE (VISUAL REFERENCE)"), "Edit with AI attaches the current-app screenshot section to the system message")
            check(adaptAttached.user.contains("Existing app source files") && adaptAttached.user.contains(ReferenceImageAttachment.adaptUserPromptNote), "Edit with AI appends the current-screenshot note to the change request")
            check(adaptAttached.images.count == 1 && adaptAttached.images.first?.base64 == normalized.base64 && adaptAttached.images.first?.mimeType == normalized.mediaType && adaptAttached.images.first?.pixelWidth == normalized.pixelWidth, "Edit with AI attaches the normalized image as multimodal image input")
            let adaptMessages = [
                AgentMessage(role: .system, content: adaptAttached.system),
                AgentMessage(role: .user, content: adaptAttached.user, images: adaptAttached.images),
            ]
            let adaptOpenAI = AgentClient.openAIMessages(adaptMessages)
            if let content = adaptOpenAI.last?["content"] as? [[String: Any]],
               let imageURL = content.last?["image_url"] as? [String: Any] {
                check(content.last?["type"] as? String == "image_url" && imageURL["url"] as? String == "data:\(normalized.mediaType);base64,\(normalized.base64)", "Edit with AI OpenAI payload carries the screenshot data URI")
                check(JSONSerialization.isValidJSONObject(adaptOpenAI), "Edit with AI OpenAI multimodal messages are valid JSON")
            } else {
                check(false, "Edit with AI OpenAI payload uses text + image_url content parts")
            }
            let adaptAnthropic = AgentClient.anthropicTurns(adaptMessages)
            if let content = adaptAnthropic.first?["content"] as? [[String: Any]],
               let source = content.last?["source"] as? [String: Any] {
                check(content.last?["type"] as? String == "image" && source["media_type"] as? String == normalized.mediaType && source["data"] as? String == normalized.base64, "Edit with AI Anthropic payload carries the screenshot base64 image block")
            } else {
                check(false, "Edit with AI Anthropic payload uses image source blocks")
            }
            let adaptGoogle = AgentClient.googleContents(adaptMessages)
            if let parts = adaptGoogle.first?["parts"] as? [[String: Any]],
               let inline = parts.last?["inlineData"] as? [String: Any] {
                check(inline["mimeType"] as? String == normalized.mediaType && inline["data"] as? String == normalized.base64, "Edit with AI Gemini payload carries the screenshot inlineData part")
            } else {
                check(false, "Edit with AI Gemini payload uses inlineData image parts")
            }
            let restored = try ReferenceImageAttachment(storedData: normalized.data, mediaType: normalized.mediaType, originalName: normalized.originalName)
            check(restored == normalized, "reference image round-trips through stored draft fields")
            do {
                _ = try ReferenceImageAttachment.normalized(from: Data())
                check(false, "empty reference image is rejected")
            } catch {
                check(true, "empty reference image is rejected")
            }
            do {
                _ = try ReferenceImageAttachment.normalized(from: Data("not an image".utf8))
                check(false, "unreadable reference image is rejected")
            } catch {
                check(true, "unreadable reference image is rejected")
            }
            let draft = ProjectDraft(
                name: "RefDraft",
                organization: "com.example",
                minimum: "18.0",
                devices: .phone,
                destinationPath: "/tmp",
                prompt: "Build an app like the attached screenshot",
                referenceImageData: normalized.data,
                referenceImageMediaType: normalized.mediaType,
                referenceImageName: normalized.originalName
            )
            do {
                let encoded = try draft.encoded()
                let decoded = try ProjectDraft.decode(encoded)
                check(decoded.referenceImageData == normalized.data && decoded.referenceImageMediaType == normalized.mediaType && decoded.referenceImageName == "reference-shot.png", "reference image persists in .iosproject draft encode/decode")
                let json = String(data: encoded, encoding: .utf8) ?? ""
                check(json.contains("\"referenceImageData\"") && json.contains("\"referenceImageMediaType\""), "reference image is stored as base64 data fields in the draft JSON")
            } catch {
                check(false, "reference image draft round-trip failed: \(error.localizedDescription)")
            }
        } catch {
            check(false, "reference image normalization failed: \(error.localizedDescription)")
        }
    }

    let sampleImage = AgentImage(mimeType: "image/png", base64: "QUJD", pixelWidth: 10, pixelHeight: 20)
    let multimodalMessages = [
        AgentMessage(role: .system, content: "System instructions"),
        AgentMessage(role: .user, content: "Build an app like this screenshot", images: [sampleImage]),
    ]
    let openAI = AgentClient.openAIMessages(multimodalMessages)
    if let content = openAI.last?["content"] as? [[String: Any]],
       let imageURL = content.last?["image_url"] as? [String: Any] {
        check(content.first?["type"] as? String == "text" && content.first?["text"] as? String == "Build an app like this screenshot", "OpenAI messages keep the text part with the image")
        check(content.last?["type"] as? String == "image_url" && imageURL["url"] as? String == "data:image/png;base64,QUJD", "OpenAI messages send image_url data URI")
        check(JSONSerialization.isValidJSONObject(openAI), "OpenAI multimodal messages are valid JSON")
    } else {
        check(false, "OpenAI multimodal messages use text + image_url content parts")
    }
    let anthropic = AgentClient.anthropicTurns(multimodalMessages)
    if let content = anthropic.first?["content"] as? [[String: Any]],
       let source = content.last?["source"] as? [String: Any] {
        check(anthropic.count == 1 && anthropic.first?["role"] as? String == "user", "Anthropic turns keep user role and omit system messages")
        check(content.last?["type"] as? String == "image" && source["type"] as? String == "base64" && source["media_type"] as? String == "image/png" && source["data"] as? String == "QUJD", "Anthropic messages send image source base64 blocks")
        check(JSONSerialization.isValidJSONObject(anthropic), "Anthropic multimodal turns are valid JSON")
    } else {
        check(false, "Anthropic multimodal turns use image source blocks")
    }
    let google = AgentClient.googleContents(multimodalMessages)
    if let parts = google.first?["parts"] as? [[String: Any]],
       let inline = parts.last?["inlineData"] as? [String: Any] {
        check(parts.first?["text"] as? String == "Build an app like this screenshot", "Gemini contents keep the text part with the image")
        check(inline["mimeType"] as? String == "image/png" && inline["data"] as? String == "QUJD", "Gemini contents send inlineData image parts")
        check(JSONSerialization.isValidJSONObject(google), "Gemini multimodal contents are valid JSON")
    } else {
        check(false, "Gemini contents use inlineData image parts")
    }
    let textOnly = AgentClient.openAIMessages([AgentMessage(role: .user, content: "Plain text")])
    check(textOnly.first?["content"] as? String == "Plain text", "text-only OpenAI messages stay plain string content")
    check(AgentClient.anthropicTurns([AgentMessage(role: .user, content: "Plain text")]).first?["content"] as? String == "Plain text", "text-only Anthropic turns stay plain string content")

    check(ModelCatalog.supportsVision(provider: .openAI, modelID: "gpt-4o-mini"), "vision detection recognizes GPT-4o")
    check(ModelCatalog.supportsVision(provider: .anthropic, modelID: "claude-sonnet-4-6"), "vision detection trusts Anthropic Claude models")
    check(ModelCatalog.supportsVision(provider: .google, modelID: "gemini-2.5-flash"), "vision detection trusts Google Gemini models")
    check(ModelCatalog.supportsVision(provider: .openRouter, modelID: "qwen/qwen2.5-vl-72b-instruct"), "vision detection recognizes VL models")
    check(!ModelCatalog.supportsVision(provider: .deepSeek, modelID: "deepseek-chat"), "vision detection flags text-only DeepSeek chat")
    check(!ModelCatalog.supportsVision(provider: .openAI, modelID: "gpt-3.5-turbo"), "vision detection flags legacy text-only models")

    // Build failure diagnostics fallback: Swift errors still parse, and any
    // other xcodebuild failure produces an excerpt for Fix with AI.
    let projectRoot = URL(fileURLWithPath: "/tmp/IosbaFailureFixture", isDirectory: true)
    let swiftFailureLog = """
    note: Using new build system
    /tmp/IosbaFailureFixture/App/ContentView.swift:12:9: error: cannot find 'missingSymbol' in scope
    ** BUILD FAILED **
    """
    let parsedSwiftErrors = BuildCompilerError.parse(swiftFailureLog, projectDirectory: projectRoot)
    check(parsedSwiftErrors.count == 1 && parsedSwiftErrors.first?.relativePath == "App/ContentView.swift" && parsedSwiftErrors.first?.line == 12, "Swift compiler diagnostics still parse from xcodebuild logs")

    let nonSwiftFailureLog = """
    CompileAssetCatalog /Users/x/DerivedData/Build/Products/Debug-iphoneos/App.app/Assets.car /tmp/App/Assets.xcassets
    error: The app icon set "AppIcon" has an unassigned child
    ** BUILD FAILED **
    The following build commands failed:
        CompileAssetCatalog /Users/x/DerivedData/Build/Products/Debug-iphoneos/App.app/Assets.car
        CompileSwift normal arm64
    Command CompileAssetCatalog failed with a nonzero exit code
    """
    check(BuildCompilerError.parse(nonSwiftFailureLog, projectDirectory: projectRoot).isEmpty, "non-Swift build failures produce no fake Swift compiler diagnostics")
    let assetExcerpt = BuildCompilerError.failureExcerpt(nonSwiftFailureLog)
    check(assetExcerpt.contains("** BUILD FAILED **") && assetExcerpt.contains("error: The app icon set") && assetExcerpt.contains("CompileAssetCatalog"), "non-Swift build failure excerpt keeps errors, failed command and builder tail")
    check(assetExcerpt.count < 6000 && BuildCompilerError.failureExcerpt("").isEmpty, "build failure excerpt is bounded and empty logs stay empty")
    let installFailureLog = """
    Unable to install /tmp/App.app on the device because the app is still open or in use.
    ** BUILD FAILED **
    """
    let installExcerpt = BuildCompilerError.failureExcerpt(installFailureLog)
    check(installExcerpt.contains("Unable to install") && installExcerpt.contains("** BUILD FAILED **"), "install/device build failure excerpt is produced for Fix with AI")

    // Build failure classification: device install / signing / Simulator failures
    // must not offer Fix with AI, while Swift errors and genuine build errors do.
    let deviceInstallFailureLog = """
    ERROR: A connection to this device could not be established. (com.apple.dt.CoreDeviceError error 4000 (0xFA0))
    Internal logic error: Connection was invalidated (com.apple.CoreDevice.ControlChannelConnectionError error 1 (0x01))
    ** ARCHIVE SUCCEEDED **
    $ '/usr/bin/xcodebuild' '-exportArchive' '-archivePath' '/Users/x/StorySpark/build/App.xcarchive' '-exportPath' '/Users/x/StorySpark/build/Export' '-exportOptionsPlist' '/Users/x/StorySpark/build/ExportOptions.plist' '-allowProvisioningUpdates'
    Exported StorySpark to: /Users/x/StorySpark/build/Export
    ** EXPORT SUCCEEDED **
    IPA: /Users/x/StorySpark/build/Export/StorySpark.ipa
    $ '/usr/bin/xcrun' 'devicectl' 'device' 'install' 'app' '--device' '4A18F383-987F-5BD2-8524-8F0EB5AECBA1' '/tmp/Payload/StorySpark.app'
    DeviceIdentifier = 4A18F383-987F-5BD2-8524-8F0EB5AECBA1
    ----------------------------------------
    Transport error (com.apple.CoreDevice.ControlChannelConnectionError error 0 (0x00))
    The operation couldn’t be completed. (Network.NWError error 54 - Connection reset by peer)
    NSDescription = Connection reset by peer
    """
    let deviceAssessment = BuildFailureClassifier.assess(log: deviceInstallFailureLog, failureSummary: "Device install failed (exit 1). See the log for details.", parsedErrorCount: 0)
    check(deviceAssessment.category == .deviceInstall && !deviceAssessment.isFixableWithAI, "device install connection failure is not offered to Fix with AI")
    check(deviceAssessment.userMessage.contains("CoreDevice") && deviceAssessment.userMessage.contains("reconnect") && deviceAssessment.userMessage.contains("Fix with AI is skipped"), "device install failure explains the connection problem and why AI repair is skipped")
    let compilerAssessment = BuildFailureClassifier.assess(log: swiftFailureLog, failureSummary: "Archive failed (exit 65). See the log for details.", parsedErrorCount: 1)
    check(compilerAssessment.category == .compilerErrors && compilerAssessment.isFixableWithAI, "parsed Swift compiler errors remain fixable with AI")
    let nonSwiftAssessment = BuildFailureClassifier.assess(log: nonSwiftFailureLog, failureSummary: "Build failed (exit 65). See the log for details.", parsedErrorCount: 0)
    check(nonSwiftAssessment.category == .sourceOrProject && nonSwiftAssessment.isFixableWithAI, "genuine xcodebuild failure without parsed diagnostics still allows AI diagnosis")
    let signingLog = """
    /Users/x/Developer/Journal/Journal.xcodeproj: error: Provisioning profile "iOS Team Provisioning Profile: io.jphsystems.Journal" doesn't match the entitlements file's value for the com.apple.developer.icloud-container-identifiers entitlement.
    ** ARCHIVE FAILED **
    """
    let signingAssessment = BuildFailureClassifier.assess(log: signingLog, failureSummary: "Archive failed (exit 65). See the log for details.", parsedErrorCount: 0)
    check(signingAssessment.category == .codeSigning && !signingAssessment.isFixableWithAI, "provisioning profile failures are treated as setup problems, not Swift fixes")
    let simulatorAssessment = BuildFailureClassifier.assess(log: "simctl install failed: Unable to boot simulator\n** BUILD FAILED **", failureSummary: "Simulator install failed (exit 1). See the log for details.", parsedErrorCount: 0)
    check(simulatorAssessment.category == .simulatorInstall && !simulatorAssessment.isFixableWithAI, "Simulator install/launch failures are not sent to Fix with AI")
    let postBuildAssessment = BuildFailureClassifier.assess(log: "** ARCHIVE SUCCEEDED **\n** EXPORT SUCCEEDED **\nPost-export handoff failed", failureSummary: "Handoff failed", parsedErrorCount: 0)
    check(postBuildAssessment.category == .postBuildSuccess && !postBuildAssessment.isFixableWithAI, "post-export failures after archive/export success are not sent to Fix with AI")
    check(!BuildFailureClassifier.assess(log: installFailureLog, failureSummary: "", parsedErrorCount: 0).isFixableWithAI, "device install refusal is not sent to Fix with AI")

    // Provisioning-profile / entitlements mismatch repair (real-device archive
    // failures such as an iCloud container missing from the profile).
    let profileMismatchLog = """
    /Users/x/Developer/Journal/Journal.xcodeproj: error: Provisioning profile "iOS Team Provisioning Profile: io.jphsystems.Journal" doesn't match the entitlements file's value for the com.apple.developer.icloud-container-identifiers entitlement. (in target 'Journal' from project 'Journal')
    ** ARCHIVE FAILED **
    """
    check(BuildEntitlementRepair.mismatchedEntitlementKey(from: profileMismatchLog) == "com.apple.developer.icloud-container-identifiers", "provisioning profile mismatch parser finds the conflicting entitlement key")
    check(BuildEntitlementRepair.mismatchedEntitlementKey(from: "some unrelated build error") == nil, "unrelated build errors produce no entitlement repair key")
    let repairRoot = fm.temporaryDirectory.appendingPathComponent("iosba-entitlement-repair-\(UUID().uuidString)", isDirectory: true)
    let repairApp = repairRoot.appendingPathComponent("Journal/Journal.entitlements")
    let repairWidget = repairRoot.appendingPathComponent("JournalWidget/JournalWidget.entitlements")
    let repairBackups = repairRoot.appendingPathComponent("Backups")
    do {
        try fm.createDirectory(at: repairApp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: repairWidget.deletingLastPathComponent(), withIntermediateDirectories: true)
        let appDict: [String: Any] = [
            "aps-environment": "development",
            "com.apple.developer.icloud-services": ["CloudKit"],
            "com.apple.developer.icloud-container-identifiers": ["iCloud.io.jphsystems.Journal"],
            "com.apple.developer.ubiquity-kvstore-identifier": "$(TeamIdentifierPrefix)$(CFBundleIdentifier)"
        ]
        let widgetDict: [String: Any] = ["com.apple.security.application-groups": ["group.io.jphsystems.Journal"]]
        try PropertyListSerialization.data(fromPropertyList: appDict, format: .xml, options: 0).write(to: repairApp)
        try PropertyListSerialization.data(fromPropertyList: widgetDict, format: .xml, options: 0).write(to: repairWidget)
        // A fake build folder entitlements file must never be edited.
        let buildEntitlement = repairRoot.appendingPathComponent("build/intermediate/Fake.entitlements")
        try fm.createDirectory(at: buildEntitlement.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: appDict, format: .xml, options: 0).write(to: buildEntitlement)

        let result = try BuildEntitlementRepair.removeEntitlement(key: "com.apple.developer.icloud-container-identifiers", projectFolder: repairRoot, backupRoot: repairBackups)
        check(result?.changedFiles == ["Journal/Journal.entitlements"], "entitlement repair removes the conflicting key only from source entitlements, not build outputs")
        check(result?.backupFiles.count == 1, "entitlement repair backs up changed entitlements before writing")
        let repairedData = try Data(contentsOf: repairApp)
        let repaired = try PropertyListSerialization.propertyList(from: repairedData, format: nil) as? [String: Any]
        check(repaired?["com.apple.developer.icloud-container-identifiers"] == nil, "entitlement repair removes the conflicting iCloud container identifier")
        check(repaired?["com.apple.developer.icloud-services"] as? [String] == ["CloudKit"] && repaired?["aps-environment"] as? String == "development", "entitlement repair preserves unrelated entitlement keys")
        let widgetStill = try PropertyListSerialization.propertyList(from: Data(contentsOf: repairWidget), format: nil) as? [String: Any]
        check(widgetStill?["com.apple.security.application-groups"] as? [String] == ["group.io.jphsystems.Journal"], "entitlement repair leaves entitlements without the key untouched")
        let buildFake = try PropertyListSerialization.propertyList(from: Data(contentsOf: buildEntitlement), format: nil) as? [String: Any]
        check(buildFake?["com.apple.developer.icloud-container-identifiers"] != nil, "entitlement repair skips build output folders")
        let second = try BuildEntitlementRepair.removeEntitlement(key: "com.apple.developer.icloud-container-identifiers", projectFolder: repairRoot, backupRoot: repairBackups)
        check(second == nil, "entitlement repair reports nothing to change when the key is already absent")
    } catch {
        check(false, "entitlement repair test setup failed: \(error.localizedDescription)")
    }
    try? fm.removeItem(at: repairRoot)

}

func testbuiltInGitHubMCPServerSeedingTokenIsolationMentionsContext() async {
    // MARK: Built-in GitHub MCP server (seeding, token isolation, mentions, context)
    // Fresh MCP storage: GitHub preset is seeded once and disabled by default.
    SettingsDatabase.remove(forKey: MCPStore.storageKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
    SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGodotMCPKey)
    AITokenStore.delete(account: "mcp.github")
    AITokenStore.delete(account: "mcp.context7")
    let mcpFresh = MCPStore.load()
    let freshGitHub = mcpFresh.first { $0.id == "github" }
    let freshSequential = mcpFresh.first { $0.id == "sequential-thinking" }
    let freshGodotMCP = mcpFresh.first { $0.id == "godot" }
    check(mcpFresh.map(\.id) == ["context7", "deepwiki", "github", "sequential-thinking", "godot"], "fresh MCP storage seeds Context7, DeepWiki, GitHub, Sequential Thinking and Godot MCP in canonical order")
    check(freshGitHub?.name == "GitHub" && freshGitHub?.url == "https://api.githubcopilot.com/mcp/" && freshGitHub?.enabled == false && freshGitHub?.builtIn == true, "built-in GitHub MCP preset is fixed, opt-in and uses https://api.githubcopilot.com/mcp/")
    check(SettingsDatabase.bool(forKey: "ai.mcpServers.seededGitHub.v1"), "fresh seeding writes the dedicated ai.mcpServers.seededGitHub.v1 marker")
    check(freshSequential?.name == "Sequential Thinking" && freshSequential?.enabled == false && freshSequential?.builtIn == true && freshSequential?.transport == .stdio && freshSequential?.command == "npx" && freshSequential?.arguments == ["--yes", "--package", "@modelcontextprotocol/server-sequential-thinking", "mcp-server-sequential-thinking"], "built-in Sequential Thinking MCP preset matches the official npx server config and starts disabled")
    check(SettingsDatabase.bool(forKey: MCPStore.seededSequentialThinkingKey), "fresh seeding writes the dedicated Sequential Thinking seeding marker")
    check(freshGodotMCP?.name == "Godot MCP" && freshGodotMCP?.enabled == false && freshGodotMCP?.builtIn == true && freshGodotMCP?.allowAgentTools == false && freshGodotMCP?.transport == .stdio && freshGodotMCP?.command == "npx" && freshGodotMCP?.arguments == ["-y", "@coding-solo/godot-mcp"], "built-in Godot MCP defaults to npx -y @coding-solo/godot-mcp over stdio, off and without agent tools")
    check(freshGodotMCP?.environment["GODOT_PATH"] == MCPStore.resolvedGodotPath() && !(freshGodotMCP?.environment["GODOT_PATH"] ?? "").isEmpty, "built-in Godot MCP resolves GODOT_PATH to the detected Godot binary or the documented fallback")
    check(SettingsDatabase.bool(forKey: MCPStore.seededGodotMCPKey), "fresh seeding writes the dedicated Godot MCP seeding marker")

    // Upgrade path for the Sequential Thinking built-in: existing rows plus a custom server.
    MCPStore.save([
        MCPServerConfig(id: "context7", name: "Context7", url: MCPStore.context7URL, enabled: false, builtIn: true),
        MCPServerConfig(id: "deepwiki", name: "DeepWiki", url: MCPStore.deepWikiURL, enabled: false, builtIn: true),
        MCPServerConfig(id: "github", name: "GitHub", url: MCPStore.gitHubURL, enabled: false, builtIn: true),
    ])
    SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGodotMCPKey)
    let mcpWithSequential = MCPStore.load()
    check(mcpWithSequential.map(\.id) == ["context7", "deepwiki", "github", "sequential-thinking", "godot"], "Sequential Thinking and Godot MCP presets are inserted once after existing built-ins on upgrade")
    check(SettingsDatabase.bool(forKey: MCPStore.seededSequentialThinkingKey), "upgrade seeding writes the Sequential Thinking marker")

    // Upgrade path: an existing database with Context7 (enabled), DeepWiki and a custom server.
    let customMCP = MCPStore.makeCustomServer(name: "My Docs", url: "https://docs.example.com/mcp")!
    MCPStore.save([
        MCPServerConfig(id: "context7", name: "Context7", url: MCPStore.context7URL, enabled: true, builtIn: true),
        MCPServerConfig(id: "deepwiki", name: "DeepWiki", url: MCPStore.deepWikiURL, enabled: false, builtIn: true),
        customMCP,
    ])
    SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
    _ = AITokenStore.save("synthetic-context7-token", account: "mcp.context7")
    let mcpUpgraded = MCPStore.load()
    let upgradedGitHub = mcpUpgraded.first { $0.isGitHub }
    check(mcpUpgraded.map(\.id) == ["context7", "deepwiki", "github", customMCP.id], "GitHub MCP preset is inserted once after existing built-ins without dropping custom servers")
    check(mcpUpgraded.first { $0.id == "context7" }?.enabled == true && mcpUpgraded.first { $0.id == "deepwiki" }?.enabled == false && upgradedGitHub?.enabled == false && upgradedGitHub?.builtIn == true, "GitHub seeding preserves existing Context7/DeepWiki enabled state and starts GitHub disabled")
    check(AITokenStore.read(account: "mcp.context7") == "synthetic-context7-token", "GitHub MCP seeding leaves existing MCP tokens untouched")
    check(SettingsDatabase.bool(forKey: MCPStore.seededGitHubKey), "existing installations receive the one-time GitHub MCP seeding marker")

    // Legacy preset URL migration: earlier builds stored https://githubcopilot.com (TLS failure).
    var legacyServers = MCPStore.load()
    if let ghIndex = legacyServers.firstIndex(where: { $0.id == "github" }) {
        legacyServers[ghIndex].url = "https://githubcopilot.com"
        legacyServers[ghIndex].enabled = true
    }
    MCPStore.save(legacyServers)
    let migratedServers = MCPStore.load()
    let migratedGitHub = migratedServers.first { $0.isGitHub }
    check(migratedGitHub?.url == "https://api.githubcopilot.com/mcp/" && migratedGitHub?.enabled == true && migratedGitHub?.builtIn == true, "legacy githubcopilot.com preset migrates to the GitHub MCP URL while preserving enabled state")
    check(migratedServers.map(\.id) == ["context7", "deepwiki", "github", customMCP.id], "GitHub URL migration keeps existing built-in and custom server rows")

    // Token isolation and masking under mcp.github.
    let ghServer = migratedGitHub ?? upgradedGitHub ?? MCPStore.gitHubDefault
    check(ghServer.tokenAccount == "mcp.github" && ghServer.tokenAccount == MCPStore.gitHubDefault.tokenAccount, "GitHub MCP token account is mcp.github")
    check(MCPStore.saveToken("synthetic-ghp-token-9876", for: ghServer), "GitHub PAT saves to the protected SQLite tokens table")
    check(SettingsDatabase.token(account: "mcp.github") == "synthetic-ghp-token-9876" && AITokenStore.read(account: "mcp.github") == "synthetic-ghp-token-9876", "GitHub PAT is stored exclusively under mcp.github")
    check(AITokenStore.read(account: "mcp.context7") == "synthetic-context7-token", "GitHub PAT does not overwrite other MCP tokens")
    check(AITokenStore.fingerprint("synthetic-ghp-token-9876") == "9876", "MCP token fingerprint exposes only the last 4 characters")
    let ghMasked = MCPStore.maskedToken(for: ghServer) ?? ""
    check(ghMasked == "••••9876" && !ghMasked.contains("synthetic-ghp"), "GitHub token is masked in the UI label")
    let ghServersJSON = (try? JSONEncoder().encode(MCPStore.load())).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    check(!ghServersJSON.contains("synthetic-ghp-token-9876"), "GitHub PAT never appears in the stored MCP server settings/draft JSON")

    // Mention parsing for @mcp:github and /mcp:github.
    let ghMention = MCPStore.mentionedServers(in: "Use @mcp:github with https://github.com/apple/sample-food-truck to add a tracker")
    check(ghMention.servers.map(\.id) == ["github"] && ghMention.unknown.isEmpty && !ghMention.strippedPrompt.contains("@mcp:github"), "@mcp:github selects the built-in GitHub server and is stripped from the query")
    check(MCPStore.mentionTokens(in: "Please /mcp:github search for login patterns") == ["github"], "/mcp:github is parsed like @mcp:github")

    // Graceful skip when GitHub MCP is enabled but no PAT is configured.
    MCPStore.setUseDuringGeneration(true)
    var onlyGitHubServers = MCPStore.load()
    for index in onlyGitHubServers.indices { onlyGitHubServers[index].enabled = onlyGitHubServers[index].id == "github" }
    MCPStore.save(onlyGitHubServers)
    MCPStore.deleteToken(for: ghServer)
    let noTokenCounter = RequestCounter()
    MockURLProtocol.handler = { _ in
        noTokenCounter.value += 1
        throw URLError(.badURL)
    }
    let noTokenLog = OutputLog()
    let noTokenContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github with https://github.com/apple/sample-food-truck to add a tracker",
        requestName: "GitHubProbe",
        onOutput: { line in noTokenLog.lines.append(line) },
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    check(noTokenContext.isEmpty && noTokenCounter.value == 0, "GitHub MCP without a saved PAT is skipped cleanly with no network request or blocking")
    check(noTokenLog.lines.contains { $0.contains("GitHub skipped") && $0.contains("Personal Access Token") }, "GitHub MCP without a saved PAT logs a short skip note")
    do {
        _ = try await MCPDiagnostics.test(server: ghServer, token: nil, session: mockSession())
        check(false, "GitHub MCP Test without a PAT should report that a token is required")
    } catch {
        check(error.localizedDescription.contains("GitHub Personal Access Token is required"), "GitHub MCP Test explains that a GitHub Personal Access Token is required")
    }

    // Context retrieval Mode A: repo-specific search_code with Authorization + X-MCP-Readonly.
    check(MCPStore.saveToken("synthetic-ghp-token-9876", for: ghServer), "GitHub PAT saved for the context retrieval test")
    let modeACapture = MCPMockCapture()
    modeACapture.tools = [[
        "name": "search_code",
        "description": "Search code",
        "inputSchema": ["type": "object", "properties": ["query": ["type": "string"]], "required": ["query"]]
    ]]
    MockURLProtocol.handler = gitHubMCPMockHandler(capture: modeACapture) { _ in
        "GitHub code result for sample-food-truck"
    }
    let modeAContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github with https://github.com/apple/sample-food-truck to add a tracker",
        requestName: "GitHubProbe",
        onOutput: nil,
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    let modeAQuery = (modeACapture.toolCalls.first?["arguments"] as? [String: Any])?["query"] as? String ?? ""
    check(modeAContext.contains("### GitHub") && modeAContext.contains("GitHub code result for sample-food-truck"), "GitHub MCP Mode A results are injected under a GitHub reference section")
    check(modeACapture.requests > 0 && modeACapture.endpoints.allSatisfy { $0.hasPrefix("https://api.githubcopilot.com/mcp/") }, "GitHub MCP requests go to https://api.githubcopilot.com/mcp/")
    check(modeACapture.authorizations.allSatisfy { $0 == "Bearer synthetic-ghp-token-9876" }, "GitHub MCP sends Authorization: Bearer <PAT> on every request")
    check(modeACapture.readonlyHeaders.allSatisfy { $0 == "true" }, "GitHub MCP sends X-MCP-Readonly: true on every request")
    check((modeACapture.toolCalls.first?["name"] as? String) == "search_code" && modeAQuery.contains("repo:apple/sample-food-truck"), "GitHub MCP Mode A calls search_code scoped with repo:owner/repo from the prompt")

    // Context retrieval Mode B: global public Swift/iOS search with language:swift.
    let modeBCapture = MCPMockCapture()
    modeBCapture.tools = [[
        "name": "search_code",
        "description": "Search code",
        "inputSchema": ["type": "object", "properties": ["query": ["type": "string"]], "required": ["query"]]
    ]]
    MockURLProtocol.handler = gitHubMCPMockHandler(capture: modeBCapture) { _ in
        "Global swift search result for water intake"
    }
    let modeBContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github to build a beautiful modern app that tracks water intake with daily goals and charts",
        requestName: "GitHubProbe",
        onOutput: nil,
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    let modeBQuery = (modeBCapture.toolCalls.first?["arguments"] as? [String: Any])?["query"] as? String ?? ""
    check(modeBContext.contains("### GitHub") && modeBContext.contains("Global swift search result for water intake"), "GitHub MCP Mode B results are injected under a GitHub reference section")
    check(modeBQuery.contains("language:swift") && !modeBQuery.contains("repo:") && modeBQuery.contains("water") && !modeBQuery.contains("beautiful") && !modeBQuery.contains("modern"), "GitHub MCP Mode B builds a global language:swift query from concise technical keywords without filler words")
    check(modeBCapture.readonlyHeaders.allSatisfy { $0 == "true" } && modeBCapture.authorizations.allSatisfy { $0 == "Bearer synthetic-ghp-token-9876" }, "GitHub MCP Mode B also sends Authorization and X-MCP-Readonly: true on every request")

    // Mode A get_file_contents fallback when search_code is not offered.
    let fileCapture = MCPMockCapture()
    fileCapture.tools = [[
        "name": "get_file_contents",
        "description": "Get file contents",
        "inputSchema": ["type": "object", "properties": ["owner": ["type": "string"], "repo": ["type": "string"], "path": ["type": "string"]], "required": ["owner", "repo", "path"]]
    ]]
    MockURLProtocol.handler = gitHubMCPMockHandler(capture: fileCapture) { _ in
        "README content from sample-food-truck"
    }
    let fileContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github with https://github.com/apple/sample-food-truck and add login",
        requestName: "GitHubProbe",
        onOutput: nil,
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    let fileArgs = (fileCapture.toolCalls.first?["arguments"] as? [String: Any]) ?? [:]
    check(fileContext.contains("README content from sample-food-truck"), "GitHub MCP falls back to get_file_contents for repository README context")
    check((fileCapture.toolCalls.first?["name"] as? String) == "get_file_contents" && (fileArgs["owner"] as? String) == "apple" && (fileArgs["repo"] as? String) == "sample-food-truck" && (fileArgs["path"] as? String) == "README.md", "GitHub MCP get_file_contents receives owner, repo and README.md path")
    check(fileCapture.readonlyHeaders.allSatisfy { $0 == "true" }, "GitHub MCP get_file_contents requests also send X-MCP-Readonly: true")

    // Skip cleanly when no meaningful technical query can be formed (only filler words).
    let fillerCounter = RequestCounter()
    MockURLProtocol.handler = { _ in
        fillerCounter.value += 1
        throw URLError(.badURL)
    }
    let fillerContext = await MCPContextProvider.gather(prompt: "@mcp:github make a beautiful modern app", requestName: "GitHubProbe", onOutput: nil, session: mockSession())
    MockURLProtocol.handler = nil
    check(fillerContext.isEmpty && fillerCounter.value == 0, "GitHub MCP skips global search cleanly when the prompt has no meaningful technical keywords")

    // Bare mention has no repository or query context.
    let emptyCounter = RequestCounter()
    MockURLProtocol.handler = { _ in
        emptyCounter.value += 1
        throw URLError(.badURL)
    }
    let bareContext = await MCPContextProvider.gather(prompt: "@mcp:github", requestName: "GitHubProbe", onOutput: nil, session: mockSession())
    MockURLProtocol.handler = nil
    check(bareContext.isEmpty && emptyCounter.value == 0, "GitHub MCP with no repository or search context is skipped cleanly")
    MCPStore.deleteToken(for: ghServer)
    AITokenStore.delete(account: "mcp.context7")
    SettingsDatabase.remove(forKey: MCPStore.storageKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
    SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)

}

func testlocalStdioMCPServersTransportPersistenceJSONRPCHandshakeMe() async {
    // MARK: Local stdio MCP servers (transport, persistence, JSON-RPC handshake, mentions)
    do {
        // Backward compatibility: legacy rows without transport decode as HTTP.
        let legacyJSON = #"[{"id":"legacy","name":"Legacy HTTP","url":"https://example.com/mcp","enabled":true,"builtIn":false}]"#
        let legacyDecoded = try JSONDecoder().decode([MCPServerConfig].self, from: Data(legacyJSON.utf8))
        check(legacyDecoded.first?.transport == .http && legacyDecoded.first?.command == "" && legacyDecoded.first?.arguments == [], "legacy MCP JSON decodes as HTTP transport with empty stdio fields")

        // Persistence round-trip for both transports in settings.sqlite3.
        SettingsDatabase.remove(forKey: MCPStore.storageKey)
        SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
        var stored = MCPStore.load()
        let httpCustom = MCPStore.makeCustomServer(name: "Remote Docs", url: "https://docs.example.com/mcp")!
        let stdioCustom = MCPStore.makeCustomStdioServer(name: "Local Mock", command: "npx", arguments: ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/example folder"], environment: ["MODE": "readonly", "API_TOKEN": "secret-never-in-draft", "GITHUB_TOKEN": "ghp_secret"])!
        check(httpCustom.transport == .http && httpCustom.url == "https://docs.example.com/mcp", "custom HTTP MCP server creation keeps the HTTP transport and endpoint")
        check(stdioCustom.transport == .stdio && stdioCustom.command == "npx" && stdioCustom.arguments.count == 3 && stdioCustom.environment["MODE"] == "readonly", "custom stdio MCP server creation stores command, arguments and environment")
        stored.append(httpCustom)
        stored.append(stdioCustom)
        MCPStore.save(stored)
        let reloaded = MCPStore.load()
        let reloadedHTTP = reloaded.first { $0.id == httpCustom.id }
        let reloadedStdio = reloaded.first { $0.id == stdioCustom.id }
        check(reloadedHTTP?.transport == .http && reloadedHTTP?.url == "https://docs.example.com/mcp", "HTTP MCP server persists and round-trips through settings.sqlite3")
        check(reloadedStdio?.transport == .stdio && reloadedStdio?.command == "npx" && reloadedStdio?.arguments == ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/example folder"] && reloadedStdio?.environment["MODE"] == "readonly", "stdio MCP server command, arguments and environment persist and round-trip through settings.sqlite3")
        check(reloadedStdio?.hasEndpoint == true && MCPStore.enabledServers().contains { $0.id == stdioCustom.id }, "enabled local stdio servers are included in enabledServers")
        check(reloadedStdio?.draftSafeEnvironment["MODE"] == "readonly" && reloadedStdio?.draftSafeEnvironment["API_TOKEN"] == nil && reloadedStdio?.draftSafeEnvironment["GITHUB_TOKEN"] == nil, "draft-safe environment keeps harmless values and excludes secret-looking environment keys/values")
        let snapshot = ProjectDraft.MCPServerSnapshot(id: stdioCustom.id, name: stdioCustom.name, url: stdioCustom.url, enabled: stdioCustom.enabled, builtIn: stdioCustom.builtIn, transport: stdioCustom.transport.rawValue, command: stdioCustom.command, arguments: stdioCustom.arguments, environment: stdioCustom.draftSafeEnvironment)
        let snapshotDecoded = try JSONDecoder().decode(ProjectDraft.MCPServerSnapshot.self, from: JSONEncoder().encode(snapshot))
        check(snapshotDecoded.transport == "stdio" && snapshotDecoded.command == "npx" && snapshotDecoded.environment?["MODE"] == "readonly" && snapshotDecoded.environment?["API_TOKEN"] == nil, "project draft MCP snapshot round-trips stdio metadata without secret environment values")
        check(MCPStore.parseArguments("  -y   \"@modelcontextprotocol/server-filesystem\"   \"/tmp/My Project\" ") == ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/My Project"], "stdio argument parser supports space-separated arguments with quotes")
        check(MCPStore.parseArguments("mcp-server-git\n--repository\n/tmp/my repo") == ["mcp-server-git", "--repository", "/tmp/my repo"], "stdio argument parser supports one argument per line")
        let parsedEnv = MCPStore.parseEnvironment("MODE=readonly\nEMPTY=\n# comment\nQUOTED=\"hello world\"")
        check(parsedEnv["MODE"] == "readonly" && parsedEnv["QUOTED"] == "hello world" && parsedEnv["EMPTY"] == "" && parsedEnv["# comment"] == nil, "stdio environment parser reads KEY=VALUE lines and ignores comments")
        check(MCPLocalPreset.appleXcode.command == "xcrun" && MCPLocalPreset.appleXcode.arguments(folder: nil) == ["mcpbridge"], "Apple Xcode preset pre-fills xcrun mcpbridge")
        check(MCPLocalPreset.filesystem.command == "npx" && MCPLocalPreset.filesystem.arguments(folder: "/tmp/ref") == ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/ref"], "Local Filesystem preset pre-fills npx filesystem server with chosen folder")
        check(MCPLocalPreset.git.command == "uvx" && MCPLocalPreset.git.arguments(folder: "/tmp/repo") == ["mcp-server-git", "--repository", "/tmp/repo"], "Local Git preset pre-fills uvx mcp-server-git with chosen repository")
        check(MCPLocalPreset.sequentialThinking.command == "npx" && MCPLocalPreset.sequentialThinking.arguments(folder: nil) == ["--yes", "--package", "@modelcontextprotocol/server-sequential-thinking", "mcp-server-sequential-thinking"] && !MCPLocalPreset.sequentialThinking.needsFolder, "Sequential Thinking local preset pre-fills the official npx package without a folder")

        // Mention routing for stdio servers (explicit mention selects even if disabled).
        let mentioned = MCPStore.mentionedServers(in: "Use @mcp:\(stdioCustom.id) to inspect this SwiftUI app")
        check(mentioned.servers.count == 1 && mentioned.servers.first?.id == stdioCustom.id && mentioned.servers.first?.isStdio == true, "explicit @mcp:<id> mention routes to a stdio server")
        check(!mentioned.strippedPrompt.contains("@mcp:"), "stdio mention token is stripped before sending the prompt")
        check(MCPStore.mentionTokens(in: "/mcp:\(stdioCustom.id) explain").first == stdioCustom.id.lowercased(), "/mcp:<id> token is recognized for stdio servers")

        // Mock stdio MCP server: initialize -> notifications/initialized -> tools/list -> tools/call, then termination.
        let mockDir = fm.temporaryDirectory.appendingPathComponent("iosba-stdio-mcp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mockDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mockDir) }
        let scriptURL = mockDir.appendingPathComponent("mock_mcp.py")
        let serverScript = #"""
        #!/usr/bin/python3
        import sys, json, os
        pidfile = os.environ.get("MOCK_MCP_PID_FILE")
        if pidfile:
            open(pidfile, "w").write(str(os.getpid()))
        logfile = os.environ.get("MOCK_MCP_LOG_FILE")
        def log(obj):
            if logfile:
                with open(logfile, "a") as f:
                    f.write(json.dumps(obj) + "\n")
        for line in sys.stdin:
            try:
                req = json.loads(line)
            except Exception:
                continue
            log(req)
            method = req.get("method")
            rid = req.get("id")
            if method == "initialize":
                resp = {"jsonrpc": "2.0", "id": rid, "result": {"protocolVersion": "2024-11-05", "capabilities": {}, "serverInfo": {"name": "Mock stdio MCP", "version": "1.0"}}}
            elif method == "notifications/initialized":
                continue
            elif method == "tools/list":
                resp = {"jsonrpc": "2.0", "id": rid, "result": {"tools": [
                    {"name": "mock_search", "description": "Search mock documentation for keywords", "inputSchema": {"type": "object", "properties": {"query": {"type": "string"}}, "required": ["query"]}},
                    {"name": "mock_write", "description": "Write a file (must never be called automatically)", "inputSchema": {"type": "object", "properties": {"path": {"type": "string"}, "content": {"type": "string"}}}}
                ]}}
            elif method == "tools/call":
                params = req.get("params", {})
                name = params.get("name", "")
                args = params.get("arguments", {})
                text = "Mock " + str(name) + " result: " + json.dumps(args, sort_keys=True)
                resp = {"jsonrpc": "2.0", "id": rid, "result": {"content": [{"type": "text", "text": text}]}}
            else:
                resp = {"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "Method not found"}}
            if rid is not None:
                sys.stdout.write(json.dumps(resp) + "\n")
                sys.stdout.flush()
        """#
        try serverScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let pidFile = mockDir.appendingPathComponent("pid.txt")
        let callLog = mockDir.appendingPathComponent("calls.jsonl")
        let mockServer = MCPServerConfig(
            id: "mock-stdio",
            name: "Mock stdio",
            enabled: true,
            builtIn: false,
            transport: .stdio,
            command: scriptURL.path,
            arguments: ["--mock"],
            environment: ["MOCK_MCP_PID_FILE": pidFile.path, "MOCK_MCP_LOG_FILE": callLog.path, "MOCK_SECRET_TOKEN": "super-secret-env-value"]
        )
        let client = try MCPStdioClient(server: mockServer, timeout: 5)
        let tools = try await client.connect()
        check(tools.map(\.name) == ["mock_search", "mock_write"], "stdio client completes initialize + notifications/initialized + tools/list handshake and returns tools")
        let livePID = client.runningProcessIdentifier
        check(livePID != nil, "stdio child process is running during the handshake")
        let callResult = try await client.callTool("mock_search", arguments: ["query": "swiftui"])
        check(callResult.contains("Mock mock_search result") && callResult.contains("swiftui"), "stdio client calls tools/call and returns text content")
        client.close()
        check(client.runningProcessIdentifier == nil, "stdio client close() terminates the child process")
        let pidText = (try? String(contentsOf: pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let pid = Int32(pidText), pid > 0 {
            check(kill(pid, 0) != 0, "mock stdio process is no longer alive after client close()")
        } else {
            check(false, "mock stdio process wrote its PID for termination verification")
        }
        let callsText = (try? String(contentsOf: callLog, encoding: .utf8)) ?? ""
        check(callsText.contains("\"method\": \"initialize\"") || callsText.contains("\"method\":\"initialize\""), "mock stdio server received initialize over stdin")
        check(callsText.contains("notifications/initialized"), "mock stdio server received notifications/initialized over stdin")
        check(callsText.contains("tools/list") && callsText.contains("tools/call") && callsText.contains("mock_search"), "mock stdio server received tools/list and tools/call")

        // Test button flow (MCPDiagnostics.test) and context retrieval terminate the process.
        let testMessage = try await MCPDiagnostics.test(server: mockServer, token: nil)
        check(testMessage.contains("Connected (local stdio)") && testMessage.contains("mock_search") && testMessage.contains("Process stopped"), "MCPDiagnostics.test works for stdio servers and reports tools + stopped process")
        try? fm.removeItem(at: callLog)
        let mentionID = MCPStore.makeCustomStdioServer(name: "Mock Retriever", command: scriptURL.path, arguments: ["--mock"], environment: mockServer.environment)!.id
        var mentionServer = mockServer
        mentionServer.id = mentionID
        mentionServer.name = "Mock Retriever"
        mentionServer.enabled = false
        var savedServers = MCPStore.load()
        savedServers.append(mentionServer)
        MCPStore.save(savedServers)
        let outputLines = LogCollector()
        let context = await MCPContextProvider.gather(
            prompt: "@mcp:\(mentionID) Build a SwiftUI dashboard with a chart and a clean list",
            requestName: "StdioProbe",
            onOutput: { line in outputLines.append(line) },
            session: nil
        )
        check(context.contains("### Mock Retriever") && context.contains("Tool mock_search:") && context.contains("Mock mock_search result"), "stdio MCP context retrieval injects returned text under the server section")
        let gatheredLog = outputLines.joined()
        check(gatheredLog.contains("local stdio process stopped"), "stdio context retrieval logs that the on-demand process stopped")
        check(!gatheredLog.contains("super-secret-env-value"), "stdio environment values are never written to Agent output")
        let gatherCalls = (try? String(contentsOf: callLog, encoding: .utf8)) ?? ""
        check(gatherCalls.contains("mock_search") && !gatherCalls.contains("\"name\": \"mock_write\"") && !gatherCalls.contains("\"name\":\"mock_write\""), "stdio smart tool selection calls the read-only search tool and never the mutating write tool")
        let lastPID = (try? String(contentsOf: pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let pid = Int32(lastPID), pid > 0 {
            check(kill(pid, 0) != 0, "stdio context retrieval terminates the process immediately after the query")
        }
        let draftSnapshot = ProjectDraft.MCPServerSnapshot(id: mentionServer.id, name: mentionServer.name, url: mentionServer.url, enabled: mentionServer.enabled, builtIn: mentionServer.builtIn, transport: mentionServer.transport.rawValue, command: mentionServer.command, arguments: mentionServer.arguments, environment: mentionServer.draftSafeEnvironment)
        check(draftSnapshot.environment?["MOCK_SECRET_TOKEN"] == nil && draftSnapshot.environment?["MOCK_MCP_PID_FILE"] != nil, "draft snapshot excludes secret environment values for stdio MCP servers")

        SettingsDatabase.remove(forKey: MCPStore.storageKey)
        SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
        SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)
    } catch {
        check(false, "stdio MCP test fixture error: \(error)")
    }

    // Swift Package Manager dependencies (issue 26): curated presets, validation,
    // AI ===PACKAGE:=== declarations, project.yml generation/merge and draft persistence.
    do {
        check(SwiftPackageDependency.curated.count >= 3, "curated SPM presets are available")
        let names = SwiftPackageDependency.curated.map(\.name)
        check(names.contains("Markdown") && names.contains("Lottie") && names.contains("Kingfisher"), "curated SPM presets include swift-markdown, Lottie and Kingfisher")
        check(SwiftPackageDependency.curated.allSatisfy { $0.isValid }, "all curated SPM presets pass HTTPS/semver/product validation")
        let markdown = SwiftPackageDependency.curated.first { $0.name == "Markdown" }!
        let kingfisher = SwiftPackageDependency.curated.first { $0.name == "Kingfisher" }!
        check(markdown.url == "https://github.com/apple/swift-markdown.git" && markdown.productName == "Markdown" && markdown.fromVersion == "0.4.0", "swift-markdown curated preset has the expected URL, product and version")

        let rawResponse = """
        <plan>
        - Build a Markdown preview app
        </plan>
        ===FILE: App/ContentView.swift===
        import SwiftUI
        ===END FILE===
        ===PACKAGE: https://github.com/apple/swift-markdown.git | 0.5.0 | Markdown===
        ===PACKAGE: https://github.com/pointfreeco/swift-composable-architecture.git | 1.15.0 | ComposableArchitecture===
        ===PACKAGE: http://github.com/example/insecure.git | 1.0.0 | Insecure===
        ===PACKAGE: https://github.com/example/badversion.git | 1.0 | BadVersion===
        ===PACKAGE: https://github.com/example/badproduct.git | 1.0.0 | Bad Product===
        ===PACKAGE: https://gitlab.com/example/repo.git | 1.0.0 | GitLabPkg===
        """
        let parsedDeclarations = SwiftPackageDependency.parseDeclarations(in: rawResponse)
        check(parsedDeclarations.packages.count == 2, "valid ===PACKAGE:=== declarations are parsed from an agent response")
        check(parsedDeclarations.packages.first?.name == "Markdown" && parsedDeclarations.packages.first?.productName == "Markdown" && parsedDeclarations.packages.first?.fromVersion == "0.5.0", "parsed SPM declaration derives the package name and keeps URL/version/product")
        check(parsedDeclarations.packages.last?.name == "ComposableArchitecture" && parsedDeclarations.packages.last?.url == "https://github.com/pointfreeco/swift-composable-architecture.git", "custom GitHub SPM declaration is accepted with a valid HTTPS URL and semantic version")
        check(parsedDeclarations.invalid.count == 4, "HTTP, non-semver, invalid product and non-GitHub SPM declarations are rejected with reasons")
        check(parsedDeclarations.invalid.allSatisfy { !$0.isEmpty }, "rejected SPM declarations include a loggable reason")
        check(SwiftPackageDependency.parsePackages("nothing here") == [], "response without SPM declarations returns no packages")
        check(SwiftPackageDependency.parseFlag("https://github.com/apple/swift-markdown.git|0.4.0|Markdown")?.name == "Markdown", "CLI --package flag value parses to a SwiftPackageDependency")
        check(SwiftPackageDependency.parseFlag("http://example.com/repo|1.0.0|Bad") == nil, "CLI --package flag rejects non-HTTPS GitHub URLs")
        check(SwiftPackageDependency.merged([markdown, markdown, SwiftPackageDependency(name: "Markdown", url: "https://github.com/dup/repo.git", fromVersion: "1.0.0", productName: "Markdown"), kingfisher]).map(\.name) == ["Markdown", "Kingfisher"], "SPM package merge deduplicates by package name")

        let promptSection = SwiftPackageDependency.promptSection(selected: [markdown])
        check(promptSection.contains("===PACKAGE: https://github.com/owner/repo.git | 1.2.3 | ProductName==="), "agent prompt documents the validated ===PACKAGE:=== declaration format")
        check(promptSection.contains("Already available in project.yml") && promptSection.contains("import Markdown") && promptSection.contains("Lottie"), "agent prompt lists selected and curated SPM packages with import product names")
        check(promptSection.contains("HTTPS") && promptSection.contains("semantic version") && promptSection.contains("never edit project.yml"), "agent prompt states HTTPS/semver validation and forbids editing project.yml")

        let packagesYAML = SwiftPackageDependency.projectYMLBlock(for: [markdown, kingfisher])
        check(packagesYAML.first == "packages:" && packagesYAML.contains("  Markdown:") && packagesYAML.contains("    url: \"https://github.com/apple/swift-markdown.git\"") && packagesYAML.contains("    from: \"0.4.0\"") && packagesYAML.contains("  Kingfisher:"), "project.yml packages: block serializes name, HTTPS URL and from version")
        let depsYAML = SwiftPackageDependency.targetDependencyLines(for: [markdown, kingfisher])
        check(depsYAML.contains("      - package: Markdown") && depsYAML.contains("        product: Markdown") && depsYAML.contains("      - package: Kingfisher"), "project.yml target dependencies: block references each package and product")

        let baseYml = """
        name: Demo
        targets:
          Demo:
            type: application
            platform: iOS
            sources:
              - Demo
            settings:
              base:
                PRODUCT_NAME: Demo
        """
        let updatedYml = SwiftPackageDependency.addingToProjectYML(baseYml, packages: [markdown], appName: "Demo")
        check(updatedYml.contains("packages:\n  Markdown:\n    url: \"https://github.com/apple/swift-markdown.git\"\n    from: \"0.4.0\"\ntargets:"), "adding an SPM package inserts the top-level packages: block before targets:")
        check(updatedYml.contains("    dependencies:\n      - package: Markdown\n        product: Markdown\n    settings:"), "adding an SPM package inserts the app target dependencies: block before settings")
        check(SwiftPackageDependency.addingToProjectYML(updatedYml, packages: [markdown], appName: "Demo") == updatedYml, "adding an already declared SPM package is idempotent")
        let updatedAgain = SwiftPackageDependency.addingToProjectYML(updatedYml, packages: [kingfisher], appName: "Demo")
        check(updatedAgain.contains("  Kingfisher:") && updatedAgain.contains("      - package: Kingfisher") && updatedAgain.components(separatedBy: "packages:").count == 2, "adding a second SPM package appends to the existing packages: block and target dependencies")
        let declared = SwiftPackageDependency.declared(in: updatedAgain)
        check(declared.map(\.name) == ["Markdown", "Kingfisher"] && declared.map(\.productName) == ["Markdown", "Kingfisher"], "declared SPM packages are detected from project.yml for Edit with AI")
        let widgetYml = """
        name: Demo
        targets:
          Demo:
            type: application
            platform: iOS
            sources:
              - Demo
            dependencies:
              - target: DemoWidget
                embed: true
            settings:
              base:
                PRODUCT_NAME: Demo
        """
        let widgetUpdated = SwiftPackageDependency.addingToProjectYML(widgetYml, packages: [markdown], appName: "Demo")
        check(widgetUpdated.contains("      - target: DemoWidget") && widgetUpdated.contains("        embed: true") && widgetUpdated.contains("      - package: Markdown\n        product: Markdown"), "adding an SPM package preserves existing widget target dependencies")

        let spmDraft = ProjectDraft(name: "SpmDraft", organization: "com.example", minimum: "18.0", devices: .universal, destinationPath: "/tmp", packages: [markdown, kingfisher])
        do {
            let encoded = try spmDraft.encoded()
            let decoded = try ProjectDraft.decode(encoded)
            check(decoded.packages == [markdown, kingfisher], "SPM packages round-trip through .iosproject draft encode/decode")
            let legacyJSON = #"{"schemaVersion":1,"name":"Legacy","organization":"com.example","minimum":"18.0","version":"0.1.0","devices":"iPhone","destinationPath":"/tmp","prompt":"","iconDescription":"","generateIcon":false}"#
            let legacy = try ProjectDraft.decode(Data(legacyJSON.utf8))
            check(legacy.packages == nil, "older .iosproject drafts without packages decode with nil packages")
        } catch {
            check(false, "SPM package draft round-trip failed: \(error.localizedDescription)")
        }
        SwiftPackageSelectionStore.save([markdown, kingfisher])
        check(SwiftPackageSelectionStore.load() == [markdown, kingfisher], "selected SPM packages persist in the settings SQLite database")
        SwiftPackageSelectionStore.save([])
        check(SwiftPackageSelectionStore.load().isEmpty, "clearing selected SPM packages removes the settings row")
    }

    // Push to GitHub (GitHubPublisher): sanitization, ignore/README, linked repo
    // persistence, payloads/error mapping, API auth and clean git remotes.
    do {
        let pub = GitHubPublisher()
        let markdown = SwiftPackageDependency.curated.first { $0.name == "Markdown" }!
        check(pub.apiBaseURL == "https://api.github.com" && GitHubPublisher.tokenAccount == "mcp.github", "GitHub publisher uses the GitHub REST API and the existing mcp.github token account")

        // Repo name sanitization.
        check(GitHubPublisher.sanitizedRepoName("My Cool App!") == "my-cool-app", "repo name sanitization lowercases and hyphenates spaces/punctuation")
        check(GitHubPublisher.sanitizedRepoName("  --Hello__World..  ") == "hello__world", "repo name sanitization trims illegal edges and collapses hyphens")
        check(GitHubPublisher.sanitizedRepoName("!!!") == "ios-app", "repo name sanitization falls back to ios-app for punctuation-only names")
        check(GitHubPublisher.sanitizedRepoName(String(repeating: "A", count: 120)).count == 100, "repo name sanitization caps names at 100 characters")
        check(GitHubPublisher.isSafePathComponent("owner") && GitHubPublisher.isSafePathComponent("my-repo.js") && !GitHubPublisher.isSafePathComponent("../evil"), "GitHub owner/repo path components are validated")

        // .gitignore generation.
        let mergedIgnore = GitHubPublisher.mergedGitignore(existing: "Pods/\nbuild/\n")
        check(mergedIgnore.contains("Pods/") && mergedIgnore.contains("build/"), ".gitignore merge keeps existing custom entries")
        for required in ["build/", ".build/", "DerivedData/", "*.ipa", "*.xcarchive", ".DS_Store", "xcuserdata/", ".iosbuildassistant/"] {
            check(mergedIgnore.contains(required), ".gitignore includes required Xcode/build artifact entry \(required)")
        }
        check(mergedIgnore.components(separatedBy: "\n").filter { $0 == "build/" }.count == 1, ".gitignore merge does not duplicate required entries")
        check(GitHubPublisher.mergedGitignore(existing: nil).contains(".iosbuildassistant/"), ".gitignore is generated from scratch when missing")

        // README generation.
        let info = GitHubProjectInfo(appName: "Demo App", bundleID: "com.example.DemoApp", minimum: "18.0", capabilities: ["iCloud", "Camera"], packages: [markdown], summary: "A friendly demo app.", organization: "com.example", devices: .phone)
        let readme = GitHubPublisher.generateREADME(info: info)
        check(readme.contains("# Demo App") && readme.contains("A friendly demo app."), "README generation includes the app name and summary")
        check(readme.contains("`com.example.DemoApp`") && readme.contains("18.0") && readme.contains("iPhone"), "README generation includes bundle ID, minimum iOS and devices")
        check(readme.contains("iCloud, Camera"), "README generation includes capabilities")
        check(readme.contains("**Markdown**") && readme.contains("product `Markdown`") && readme.contains("0.4.0") && readme.contains("swift-markdown"), "README generation includes SPM dependency summary")
        let readmeEmpty = GitHubProjectInfo(appName: "Plain", bundleID: "com.example.Plain", minimum: "18.0", capabilities: [], packages: [], summary: "", organization: "com.example", devices: .universal)
        let plainREADME = GitHubPublisher.generateREADME(info: readmeEmpty)
        check(plainREADME.contains("Capabilities\n\nNone") && plainREADME.contains("Swift Package Manager dependencies\n\nNone"), "README generation prints None when no capabilities or packages are configured")

        // Request payload construction and endpoints.
        let privatePayload = GitHubRepoRequest(name: "my-app", description: "Private app", isPrivate: true, owner: nil).payload()
        let publicPayload = GitHubRepoRequest(name: "my-app", description: "", isPrivate: false, owner: nil).payload()
        check((privatePayload["private"] as? Bool) == true && (publicPayload["private"] as? Bool) == false, "repo creation payload sets public/private visibility correctly")
        check((privatePayload["name"] as? String) == "my-app" && (privatePayload["description"] as? String) == "Private app" && (privatePayload["auto_init"] as? Bool) == false, "repo creation payload includes name, description and auto_init=false")
        check(GitHubPublisher.repositoryCreationURL(owner: nil, login: "alice").absoluteString == "https://api.github.com/user/repos", "personal repository creation POSTs to /user/repos")
        check(GitHubPublisher.repositoryCreationURL(owner: "alice", login: "alice").absoluteString == "https://api.github.com/user/repos", "owner equal to the authenticated login uses /user/repos")
        check(GitHubPublisher.repositoryCreationURL(owner: "acme-org", login: "alice").absoluteString == "https://api.github.com/orgs/acme-org/repos", "organization repository creation POSTs to /orgs/{org}/repos")

        // Error mapping.
        let unauthorized = GitHubPublisher.mapAPIError(status: 401, data: Data(#"{"message":"Bad credentials"}"#.utf8))
        check(unauthorized == .invalidToken && unauthorized.errorDescription?.contains("HTTP 401") == true, "HTTP 401 maps to an actionable invalid-token error")
        let forbidden = GitHubPublisher.mapAPIError(status: 403, data: Data(#"{"message":"Resource not accessible by personal access token"}"#.utf8))
        check(forbidden == .missingScope("this request") && forbidden.errorDescription?.contains("repo scope") == true && forbidden.errorDescription?.contains("public_repo") == true && forbidden.errorDescription?.contains("github.com/settings/tokens") == true, "HTTP 403 maps to an actionable repo/public_repo scope error")
        check(forbidden.errorDescription?.contains("fine-grained") == true, "403 scope error also explains fine-grained PAT permissions")
        let rateLimited = GitHubPublisher.mapAPIError(status: 403, data: Data(#"{"message":"API rate limit exceeded for 1.2.3.4."}"#.utf8))
        if case .api(let status, let msg) = rateLimited {
            check(status == 403 && msg.lowercased().contains("rate limit") && !msg.contains("repo scope"), "HTTP 403 rate-limit is reported as a rate limit, not a missing scope")
        } else { check(false, "HTTP 403 rate limit maps to a rate-limit API error") }
        let unavailableRepo = GitHubPublisher.mapAPIError(status: 404, data: Data(#"{"message":"Not Found"}"#.utf8), operation: "accessing repository jphermans/hallo")
        check(unavailableRepo == .repositoryUnavailable("jphermans/hallo") && unavailableRepo.errorDescription?.contains("does not exist") == true && unavailableRepo.errorDescription?.contains("cannot see it") == true && unavailableRepo.errorDescription?.contains("choose a different repository name") == true, "HTTP 404 on an existing repository is explained as missing access or missing repository")

        let notFoundCreate = GitHubPublisher.mapAPIError(status: 404, data: Data(#"{"message":"Not Found"}"#.utf8), operation: "creating a repository")
        check(notFoundCreate == .missingScope("creating a repository"), "HTTP 404 on repository creation maps to the actionable scope error")
        let existsData = Data(#"{"message":"Repository creation failed.","errors":[{"resource":"Repository","code":"custom","field":"name","message":"name already exists on this account"}]}"#.utf8)
        let exists = GitHubPublisher.mapAPIError(status: 422, data: existsData)
        if case .repositoryExists = exists {
            check(exists.errorDescription?.contains("already exists") == true, "HTTP 422 name-already-exists maps to repositoryExists")
        } else {
            check(false, "HTTP 422 name-already-exists should map to repositoryExists")
        }
        let invalid422 = GitHubPublisher.mapAPIError(status: 422, data: Data(#"{"message":"Validation Failed"}"#.utf8))
        if case .validation(let reason) = invalid422 { check(reason.contains("Validation Failed"), "other HTTP 422 errors map to validation") } else { check(false, "other HTTP 422 errors should map to validation") }
        // Token storage reuses SQLite tokens table under mcp.github.
        let pushToken = ["synthetic", "ghp", "push", "token", "9876"].joined(separator: "-")
        let redactedAuth = GitHubPublisher.redact("Authorization: Bearer " + pushToken + " failed", token: pushToken)
        let redactedToken = GitHubPublisher.redact("token " + pushToken, token: pushToken)
        check(redactedAuth.contains("***") && !redactedToken.contains("9876"), "GitHub log redaction removes raw tokens")
        check(GitHubPublisher.saveToken(pushToken) && GitHubPublisher.storedToken() == pushToken, "GitHubPublisher reuses/saves the mcp.github token in SQLite")
        check(GitHubPublisher.maskedStoredToken() == "••••9876", "GitHubPublisher masks the stored token to the last 4 characters")
        check(SettingsDatabase.token(account: "mcp.github") == pushToken && (SettingsDatabase.string(forKey: "github.linkedRepos.v1") ?? "").contains(pushToken) == false, "GitHub token lives in the tokens table, never the linked repo settings")
        check(GitHubPublisher.isCleanRemoteURL("https://github.com/alice/demo.git", owner: "alice", repo: "demo") && !GitHubPublisher.isCleanRemoteURL("https://\(pushToken)@github.com/alice/demo.git", owner: "alice", repo: "demo"), "clean remote URL check rejects credentialed GitHub URLs")

        // Local git preparation: .gitignore/README, initial and update commits, clean origin URL.
        let repoRoot = fm.temporaryDirectory.appendingPathComponent("iosba-github-publish-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: repoRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: repoRoot) }
        try? "name: Demo\noptions:\n  deploymentTarget:\n    iOS: \"18.0\"\ntargets:\n  Demo:\n    type: application\n    platform: iOS\n    settings:\n      base:\n        PRODUCT_BUNDLE_IDENTIFIER: com.example.Demo\n".write(to: repoRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        try? "import SwiftUI\n".write(to: repoRoot.appendingPathComponent("Demo.swift"), atomically: true, encoding: .utf8)
        let projectInfo = GitHubPublisher.projectInfo(in: repoRoot)
        check(projectInfo.appName == "Demo" && projectInfo.bundleID == "com.example.Demo" && projectInfo.minimum == "18.0", "project info is read from project.yml for README/description")
        let wroteIgnore = (try? GitHubPublisher.ensureGitignore(in: repoRoot)) ?? false
        let wroteReadme = (try? GitHubPublisher.ensureReadme(in: repoRoot, info: projectInfo)) ?? false
        check(wroteIgnore, "ensureGitignore writes .gitignore when missing")
        check(wroteReadme, "ensureReadme writes README.md when missing")
        let existingReadme = "# Custom README\n"
        try? existingReadme.write(to: repoRoot.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let rewroteReadme = try? GitHubPublisher.ensureReadme(in: repoRoot, info: projectInfo)
        check(rewroteReadme == false, "ensureReadme never overwrites an existing README.md")
        if let prep = try? GitHubPublisher.prepareLocalRepository(folder: repoRoot, owner: "alice", repo: "demo", commitMessage: "Initial commit from iOS Build Assistant") {
            check(prep.committed && prep.commitMessage == "Initial commit from iOS Build Assistant" && prep.branch == "main", "initial git preparation commits on main with the initial commit message")
            check(prep.remoteURL == "https://github.com/alice/demo.git", "git origin uses the clean HTTPS GitHub URL")
        } else {
            check(false, "initial git preparation should succeed")
        }
        let configText = (try? String(contentsOf: repoRoot.appendingPathComponent(".git/config"), encoding: .utf8)) ?? ""
        check(configText.contains("url = https://github.com/alice/demo.git"), ".git/config stores the clean origin URL")
        check(!configText.contains(pushToken) && !configText.contains("x-access-token") && !configText.contains("Authorization"), ".git/config never contains the PAT, askpass token or auth headers")
        let headMessage = (try? GitHubPublisher.runGitSync(["log", "-1", "--pretty=%s"], in: repoRoot))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        check(headMessage == "Initial commit from iOS Build Assistant", "initial commit uses Initial commit from iOS Build Assistant")
        try? "import SwiftUI\n// updated\n".write(to: repoRoot.appendingPathComponent("Demo.swift"), atomically: true, encoding: .utf8)
        if let updatePrep = try? GitHubPublisher.prepareLocalRepository(folder: repoRoot, owner: "alice", repo: "demo", commitMessage: "") {
            check(updatePrep.committed && updatePrep.commitMessage == "Update from iOS Build Assistant", "subsequent change without a custom message uses Update from iOS Build Assistant")
        } else {
            check(false, "update git preparation should succeed")
        }
        if let noChangePrep = try? GitHubPublisher.prepareLocalRepository(folder: repoRoot, owner: "alice", repo: "demo", commitMessage: "") {
            check(noChangePrep.committed == false, "repeated push preparation with no changes does not create an empty commit")
        } else {
            check(false, "no-change git preparation should succeed")
        }
        let originAfter = (try? GitHubPublisher.runGitSync(["config", "--local", "--get", "remote.origin.url"], in: repoRoot))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        check(originAfter == "https://github.com/alice/demo.git" && !originAfter.contains(pushToken) && !originAfter.contains("@"), "local remote.origin.url contains no PAT or credentials after preparation")

        // Linked repository persisted in .iosproject draft and settings SQLite.
        try? GitHubPublisher.recordLinkedRepository(folder: repoRoot, owner: "alice", repo: "demo")
        let linked = GitHubPublisher.linkedRepository(forFolder: repoRoot)
        check(linked?.fullName == "alice/demo", "linked owner/repo is persisted and read back for subsequent pushes")
        let draftURL = repoRoot.appendingPathComponent(ProjectDraft.fileName(for: "Demo"))
        if let data = try? Data(contentsOf: draftURL), let draft = try? ProjectDraft.decode(data) {
            check(draft.githubRepository == "alice/demo", "linked repository is stored in the .iosproject draft metadata")
            let json = String(data: data, encoding: .utf8) ?? ""
            check(!json.contains(pushToken) && !json.contains("Authorization") && !json.contains("x-access-token"), ".iosproject draft never stores the PAT or git credentials")
        } else {
            check(false, "recordLinkedRepository creates/updates the .iosproject draft")
        }

        // GitHub API requests: Authorization header, identity/orgs endpoints, create payload.
        let capture = GitHubMockCapture()
        MockURLProtocol.handler = { request in
            let bodyData = mockRequestBody(request)
            let body = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            capture.requests.append((request.httpMethod ?? "", request.url?.absoluteString ?? "", request.value(forHTTPHeaderField: "Authorization"), body))
            let url = request.url?.absoluteString ?? ""
            var object: [String: Any] = [:]
            if url.hasSuffix("/user") { object = ["login": "alice", "name": "Alice"] }
            else if url.contains("/user/orgs") { object = [:] }
            else if url.hasSuffix("/user/repos") { object = ["name": "my-app", "html_url": "https://github.com/alice/my-app", "clone_url": "https://github.com/alice/my-app.git", "private": true, "owner": ["login": "alice"]] }
            let status = url.contains("/user/orgs") ? 200 : (url.hasSuffix("/user/repos") ? 201 : 200)
            let data: Data
            if url.contains("/user/orgs") { data = try! JSONSerialization.data(withJSONObject: [["login": "acme-org"]]) }
            else { data = try! JSONSerialization.data(withJSONObject: object) }
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        let mockPublisher = GitHubPublisher(session: mockSession())
        do {
            let fetchedIdentity = try await mockPublisher.fetchIdentity(token: pushToken)
            let createdRepo = try await mockPublisher.createRepository(request: GitHubRepoRequest(name: "My App!", description: "Nice app", isPrivate: true, owner: nil), token: pushToken, login: "alice")
            MockURLProtocol.handler = nil
            check(fetchedIdentity.login == "alice" && fetchedIdentity.organizations == ["acme-org"] && fetchedIdentity.accounts.map(\.login) == ["alice", "acme-org"], "GitHub identity fetch returns the login and owned organizations for the owner picker")
            check(capture.requests.allSatisfy { $0.auth == "Bearer \(pushToken)" }, "all GitHub API requests send Authorization: Bearer <PAT>")
            check(capture.requests.first?.url == "https://api.github.com/user" && capture.requests.contains { $0.url.contains("https://api.github.com/user/orgs") }, "identity/org requests use api.github.com/user and /user/orgs")
            let createRequest = capture.requests.first { $0.url == "https://api.github.com/user/repos" }
            check(createRequest?.method == "POST" && (createRequest?.body?["name"] as? String) == "my-app" && (createRequest?.body?["description"] as? String) == "Nice app" && (createRequest?.body?["private"] as? Bool) == true && (createRequest?.body?["auto_init"] as? Bool) == false, "createRepository POSTs the sanitized private payload to /user/repos")
            check(createdRepo.owner == "alice" && createdRepo.name == "my-app" && createdRepo.htmlURL == "https://github.com/alice/my-app" && createdRepo.created && createdRepo.isPrivate, "repository creation response is decoded with owner, name, URL and visibility")
        } catch {
            MockURLProtocol.handler = nil
            check(false, "GitHub API mock test failed: \(error.localizedDescription)")
        }
        GitHubPublisher.clearToken()
    }

    // Local Git history + code diff viewer (issue 25).
    do {
        let old = "let a = 1\nlet b = 2\n"
        let new = "let a = 1\nlet b = 3\nlet c = 4\n"
        let diff = CodeDiffEngine.diff(path: "App/Sample.swift", oldText: old, newText: new)
        check(diff?.added == 2 && diff?.removed == 1, "code diff counts added and removed lines")
        check(CodeDiffEngine.diff(path: "App/Sample.swift", oldText: old, newText: old) == nil, "code diff returns nil for identical files")
        let newFileDiff = CodeDiffEngine.diff(path: "App/New.swift", oldText: "", newText: "import SwiftUI\n", isNewFile: true)
        check(newFileDiff?.isNewFile == true && newFileDiff?.added == 2 && newFileDiff?.removed == 0, "code diff marks new files with added lines")
        if let diff {
            let rows = CodeDiffEngine.lines(for: diff)
            check(rows.contains { $0.kind == .removed && $0.text == "let b = 2" } && rows.contains { $0.kind == .added && $0.text == "let b = 3" } && rows.contains { $0.kind == .context && $0.text == "let a = 1" }, "code diff viewer lines include removed, added and context lines")
        } else {
            check(false, "code diff rows should be produced")
        }
        check(LocalGitHistory.editPromptSummary("Add a leaderboard with scores\nand a reset button") == "Edit with AI: Add a leaderboard with scores and a reset button", "Edit with AI commit message derives a concise prompt summary")
        check(LocalGitHistory.editPromptSummary("   ") == "Edit with AI", "Edit with AI commit message falls back when prompt is empty")

        let gitRoot = fm.temporaryDirectory.appendingPathComponent("iosba-local-git-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: gitRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: gitRoot) }
        try? "import SwiftUI\n".write(to: gitRoot.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        let created = LocalGitHistory.initializeAndCommit(folder: gitRoot, message: "Create with AI")
        check(created && LocalGitHistory.hasGitRepository(gitRoot), "new project folder is initialized as a local Git repository with an initial commit")
        check(LocalGitHistory.headMessage(in: gitRoot) == "Create with AI", "initial project commit uses the Create with AI message")
        try? "import SwiftUI\n// edited\n".write(to: gitRoot.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        check(LocalGitHistory.commitIfPossible(folder: gitRoot, message: "Edit with AI: add feature"), "Edit with AI commits after verified file writes")
        check(LocalGitHistory.headMessage(in: gitRoot) == "Edit with AI: add feature", "Edit with AI commit uses the descriptive prompt summary")
        check(LocalGitHistory.commitIfPossible(folder: gitRoot, message: "Fix with AI") == false && LocalGitHistory.headMessage(in: gitRoot) == "Edit with AI: add feature", "no commit is created when files did not change")
        try? "import SwiftUI\n// fixed\n".write(to: gitRoot.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        check(LocalGitHistory.commitIfPossible(folder: gitRoot, message: "Fix with AI") && LocalGitHistory.headMessage(in: gitRoot) == "Fix with AI", "Fix with AI commits with the Fix with AI message")
        let gitConfig = (try? String(contentsOf: gitRoot.appendingPathComponent(".git/config"), encoding: .utf8)) ?? ""
        check(!gitConfig.contains("remote") && !gitConfig.contains("http"), "local automatic Git history never adds a remote or credentials to .git/config")
    }

    // Push readiness badge (LocalGitHistory.pushStatus).
    do {
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-push-status-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try? "let a = 1\n".write(to: root.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        _ = LocalGitHistory.initializeAndCommit(folder: root, message: "Create with AI")
        var status = LocalGitHistory.pushStatus(for: root)
        check(status.hasRepository && status.hasHead && !status.hasRemote && status.needsPush, "local repo without a remote is marked as ready to push")
        check(status.badgeText == "New commit ready", "push badge text is New commit ready")
        check(status.tooltip.contains("not pushed") && status.tooltip.contains("no GitHub remote"), "push tooltip explains unpushed commits and missing remote")
        check(status.unpushedCommits == 1 && status.changedFiles == 0, "fresh local commit counts as one unpushed commit")

        // Add a local bare remote and push so the branch has an upstream.
        let bare = fm.temporaryDirectory.appendingPathComponent("iosba-push-bare-\(UUID().uuidString).git", isDirectory: true)
        _ = try? LocalGitHistory.git(["init", "--bare", bare.path], in: root)
        defer { try? fm.removeItem(at: bare) }
        _ = try? LocalGitHistory.git(["remote", "add", "origin", bare.path], in: root)
        let pushed = try? LocalGitHistory.git(["push", "-u", "origin", "main"], in: root)
        check(pushed?.status == 0, "test repo pushes to local bare remote")
        status = LocalGitHistory.pushStatus(for: root)
        check(status.hasRemote && !status.needsPush && status.badgeText == nil && status.unpushedCommits == 0, "clean repo matching its remote has no push badge")

        try? "let a = 2\n".write(to: root.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        status = LocalGitHistory.pushStatus(for: root)
        check(status.needsPush && status.changedFiles == 1 && status.badgeText == "New commit ready", "uncommitted file edit marks push as ready")
        _ = LocalGitHistory.initializeAndCommit(folder: root, message: "Edit with AI: change value")
        status = LocalGitHistory.pushStatus(for: root)
        check(status.needsPush && status.unpushedCommits == 1 && status.changedFiles == 0, "new local commit after a push shows one unpushed commit")
        check(status.tooltip.contains("1 local commit not pushed"), "tooltip reports the unpushed commit count")

        let nonRepo = fm.temporaryDirectory.appendingPathComponent("iosba-nonrepo-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: nonRepo, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: nonRepo) }
        let empty = LocalGitHistory.pushStatus(for: nonRepo)
        check(!empty.hasRepository && !empty.needsPush && empty.badgeText == nil, "folder without Git is not marked ready to push")
    }

    // Prompt files (.txt / .md) with Markdown stripping before use.
    do {
        let dir = fm.temporaryDirectory.appendingPathComponent("iosba-prompt-files-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let txtURL = dir.appendingPathComponent("idea.txt")
        try? "  Build a **plain** txt app with #literal markers.\n".write(to: txtURL, atomically: true, encoding: .utf8)
        let loadedTxt = try? PromptFileLoader.load(from: txtURL)
        check(loadedTxt?.wasMarkdown == false && loadedTxt?.fileName == "idea.txt", "loading a .txt prompt reports plain text and the file name")
        check(loadedTxt?.text == "Build a **plain** txt app with #literal markers.", ".txt prompt content is trimmed but not Markdown-stripped")

        let markdown = """
        ---
        title: Ignored front matter
        ---
        # Build a **Notes** App

        > A *simple* note app with `@Observable` state and [SwiftUI](https://developer.apple.com/swiftui).

        - [ ] Add notes
        - Keep snake_case_name intact

        | Feature | Priority |
        | --- | ---: |
        | Search | High |

        ```swift
        let total_count = 1 // **keep** code
        ```
        """
        let mdURL = dir.appendingPathComponent("idea.md")
        try? markdown.write(to: mdURL, atomically: true, encoding: .utf8)
        let loadedMd = try? PromptFileLoader.load(from: mdURL)
        check(loadedMd?.wasMarkdown == true && loadedMd?.fileName == "idea.md", "loading a .md prompt reports Markdown and the file name")
        let clean = loadedMd?.text ?? ""
        check(clean.contains("Build a Notes App") && !clean.contains("# Build") && !clean.contains("**Notes**"), "Markdown headings, bold markers and emphasis are stripped from .md prompts")
        check(clean.contains("A simple note app with @Observable state and SwiftUI (https://developer.apple.com/swiftui).") && !clean.contains("`") && !clean.contains("> A simple"), "inline code, blockquotes, links and emphasis are converted to plain prompt text")
        check(clean.contains("- Add notes") && !clean.contains("- [ ]"), "task-list checkboxes are removed while keeping the list item")
        check(clean.contains("Keep snake_case_name intact"), "underscore identifiers are not damaged by Markdown stripping")
        check(clean.contains("Feature  Priority") && clean.contains("Search  High") && !clean.contains("|"), "Markdown table rows become plain text and separator rows are removed")
        check(clean.contains("let total_count = 1 // **keep** code") && !clean.contains("```"), "fenced code content is preserved while fence markers are removed")
        check(!clean.contains("title: Ignored front matter") && !clean.contains("---"), "YAML front matter and horizontal rules are removed from .md prompts")
        check(!clean.contains("\n\n\n"), "Markdown stripping collapses excess blank lines")

        let markdownLongURL = dir.appendingPathComponent("other.markdown")
        try? "# Title\n\nBody".write(to: markdownLongURL, atomically: true, encoding: .utf8)
        check((try? PromptFileLoader.load(from: markdownLongURL))?.text == "Title\n\nBody", ".markdown files are supported and stripped too")

        let unsupportedURL = dir.appendingPathComponent("prompt.rtf")
        try? "Hello".write(to: unsupportedURL, atomically: true, encoding: .utf8)
        do {
            _ = try PromptFileLoader.load(from: unsupportedURL)
            check(false, "unsupported prompt file extensions should be rejected")
        } catch {
            check(error.localizedDescription.contains(".txt or .md") && error.localizedDescription.contains(".rtf"), "unsupported prompt file error names the allowed .txt/.md types")
        }

        let emptyURL = dir.appendingPathComponent("empty.md")
        try? "---\ntitle: Only front matter\n---\n---\n".write(to: emptyURL, atomically: true, encoding: .utf8)
        do {
            _ = try PromptFileLoader.load(from: emptyURL)
            check(false, "a Markdown file that strips down to nothing should be rejected")
        } catch {
            check(error.localizedDescription.contains("empty"), "an empty prompt file is rejected with a clear empty-file error")
        }
    }

    // Markdown Help loader (front matter, headings, lists, callouts, code, images).
    do {
        let sample = """
        ---
        id: sample
        title: Sample Page
        subtitle: A short subtitle
        icon: hammer
        category: Getting started
        order: 3
        ---

        ## First heading

        A paragraph with **bold** text and `inline code`.

        - one item
        - two items

        1. first step
        2. second step

        > A note worth reading.

        ```
        echo hello
        ```

        ![A caption](help-main)
        """
        let doc = HelpMarkdown.parse(text: sample)
        check(doc.id == "sample" && doc.title == "Sample Page" && doc.subtitle == "A short subtitle" && doc.category == "Getting started" && doc.order == 3, "markdown help parses front matter metadata")
        let headings = doc.blocks.compactMap { block -> String? in if case .heading(2, let t) = block { return t }; return nil }
        check(headings == ["First heading"], "markdown help parses headings")
        check(doc.blocks.contains { if case .paragraph(let t) = $0 { return t.contains("**bold**") }; return false }, "markdown help parses paragraphs with inline markdown preserved")
        check(doc.blocks.contains { if case .bullets(let items) = $0 { return items == ["one item", "two items"] }; return false }, "markdown help parses bullet lists")
        check(doc.blocks.contains { if case .numbered(let items) = $0 { return items == ["first step", "second step"] }; return false }, "markdown help parses numbered lists")
        check(doc.blocks.contains { if case .quote(let t) = $0 { return t == "A note worth reading." }; return false }, "markdown help parses callout quotes")
        check(doc.blocks.contains { if case .code(let t) = $0 { return t == "echo hello" }; return false }, "markdown help parses fenced code blocks")
        check(doc.blocks.contains { if case .image(let resource, let caption) = $0 { return resource == "help-main" && caption == "A caption" }; return false }, "markdown help parses image captions and resources")
        let fallback = HelpMarkdown.parse(text: "# Plain title\n\nJust text.", fallbackID: "fallback")
        check(fallback.title == "Plain title" && fallback.id == "fallback", "markdown help falls back to first heading and filename")
    }

}

func testversionReaderBumpHelpersIssue18() async {
    // MARK: version reader/bump helpers (issue 18)
    do {
        let yml = "        MARKETING_VERSION: 1.4.2\n        CURRENT_PROJECT_VERSION: 7\n"
        let parsedYml = ProjectVersionResolver.projectYMLVersion(in: yml)
        check(parsedYml.marketing == "1.4.2" && parsedYml.build == "7", "project.yml version parser reads MARKETING_VERSION and CURRENT_PROJECT_VERSION")
        let pbx = "MARKETING_VERSION = 1.4.2;\nCURRENT_PROJECT_VERSION = 7;\n"
        check(ProjectVersionResolver.newest(ProjectVersionResolver.marketingVersions(inPbxproj: pbx)) == "1.4.2", "pbxproj version parser reads MARKETING_VERSION")
        check(ProjectVersionResolver.buildNumbers(inPbxproj: pbx).compactMap { Int($0) }.max() == 7, "pbxproj version parser reads CURRENT_PROJECT_VERSION")
        let settings = "    MARKETING_VERSION = 2.0.0\n    CURRENT_PROJECT_VERSION = 12\n"
        let parsedSettings = ProjectVersionResolver.buildSettingsVersion(in: settings)
        check(parsedSettings.marketing == "2.0.0" && parsedSettings.build == "12", "xcodebuild -showBuildSettings version parser reads both values")
        check(ProjectVersionResolver.bump("0.1.0", by: .patch) == "0.1.1", "patch bump increments the third component")
        check(ProjectVersionResolver.bump("1.4.2", by: .minor) == "1.5.0", "minor bump resets patch and increments minor")
        check(ProjectVersionResolver.bump("1.4.2", by: .major) == "2.0.0", "major bump resets minor and patch")
        check(ProjectVersionResolver.bump("1.4", by: .patch) == "1.4.1", "patch bump on a two-component version produces three components")
        let info = ProjectVersionInfo(marketingVersion: "0.1.0", buildNumber: "2")
        check(info.display == "Version 0.1.0 (build 2)", "version info display shows marketing version and build number")
    }

}

func testdevicesSimulatorsDeviceManager() async {
    // MARK: Devices & Simulators (DeviceManager)
    do {
        let simctlJSON = """
        {
          "devices" : {
            "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4" : [
              {
                "dataPath" : "/tmp/Duo",
                "isAvailable" : true,
                "name" : "iPhone Duo",
                "state" : "Booted",
                "udid" : "11111111-AAAA-BBBB-CCCC-111111111111"
              }
            ],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-5" : [
              {
                "dataPath" : "/tmp/SE",
                "isAvailable" : true,
                "name" : "iPhone SE (3rd generation)",
                "state" : "Shutdown",
                "udid" : "22222222-AAAA-BBBB-CCCC-222222222222"
              },
              {
                "dataPath" : "/tmp/Unavailable",
                "isAvailable" : false,
                "name" : "Unavailable Phone",
                "state" : "Shutdown",
                "udid" : "33333333-AAAA-BBBB-CCCC-333333333333"
              }
            ],
            "com.apple.CoreSimulator.SimRuntime.watchOS-12-0" : [
              {
                "dataPath" : "/tmp/Watch",
                "isAvailable" : true,
                "name" : "Apple Watch",
                "state" : "Shutdown",
                "udid" : "44444444-AAAA-BBBB-CCCC-444444444444"
              }
            ]
          }
        }
        """
        let sims = try DeviceManager.parseSimulators(from: Data(simctlJSON.utf8))
        check(sims.count == 2, "simctl list devices -j parser keeps only available iOS simulators")
        check(sims.first?.name == "iPhone Duo" && sims.first?.isBooted == true, "simctl parser detects Booted state and sorts booted first")
        check(sims.first?.runtime == "iOS 27.2", "simctl parser extracts readable iOS runtime from the CoreSimulator identifier")
        check(sims.last?.name == "iPhone SE (3rd generation)" && sims.last?.isBooted == false && sims.last?.runtime == "iOS 26.5", "simctl parser keeps Shutdown state and runtime version")
        check(DeviceManager.runtimeDisplay(for: "com.apple.CoreSimulator.SimRuntime.iOS-18-2") == "iOS 18.2", "CoreSimulator runtime display handles standard iOS identifiers")
        check(DeviceManager.runtimeDisplay(for: "com.apple.CoreSimulator.SimRuntime.watchOS-12-0") == nil, "non-iOS runtimes are excluded from Devices & Simulators")
        check(DeviceManager.simulatorListArguments() == ["simctl", "list", "devices", "available", "-j"], "simctl list devices uses the available JSON arguments")
        check(DeviceManager.bootArguments(udid: "UDID-1") == ["simctl", "boot", "UDID-1"], "simctl boot argument construction")
        check(DeviceManager.shutdownArguments(udid: "UDID-1") == ["simctl", "shutdown", "UDID-1"], "simctl shutdown argument construction")
        check(DeviceManager.eraseArguments(udid: "UDID-1") == ["simctl", "erase", "UDID-1"], "simctl erase argument construction")
        check(DeviceManager.uninstallArguments(udid: "UDID-1", bundleID: "com.example.Demo") == ["simctl", "uninstall", "UDID-1", "com.example.Demo"], "simctl uninstall argument construction")
        check(DeviceManager.listAppsArguments(udid: "UDID-1") == ["simctl", "listapps", "UDID-1"], "simctl listapps argument construction")
        check(DeviceManager.unpairArguments(udid: "DEVICE-1") == ["devicectl", "manage", "unpair", "--device", "DEVICE-1"], "devicectl manage unpair argument construction forgets a stale paired physical device")
        let plainLog = DeviceManager.logStreamArguments(udid: "UDID-1")
        check(plainLog.prefix(8) == ["simctl", "spawn", "UDID-1", "log", "stream", "--style", "compact"] && !plainLog.contains("--predicate"), "log stream command uses simctl spawn log stream --style compact")
        let filteredLog = DeviceManager.logStreamArguments(udid: "UDID-1", processFilter: "Pulse\"Notes")
        check(filteredLog.contains("--predicate"), "non-empty process filter adds a unified-log predicate")
        let predicate = DeviceManager.logPredicate(processFilter: "PulseNotes") ?? ""
        check(predicate.contains("process == \"PulseNotes\"") && predicate.contains("processImagePath CONTAINS[c] \"PulseNotes\""), "log predicate matches process name and image path")
        check((DeviceManager.logPredicate(processFilter: "Pulse\"Notes") ?? "").contains("Pulse\\\"Notes"), "log predicate escapes quotes in the process or bundle filter")
        check(DeviceManager.isAlreadyBootedMessage("Unable to boot device because it is already booted"), "already-booted simulator errors are recognized and ignored")
        check(!DeviceManager.isAlreadyBootedMessage("Device type not supported"), "unrelated boot errors are not treated as already booted")

        let deviceCtlJSON = """
        {
          "result" : {
            "devices" : [
              {
                "identifier" : "PHYSICAL-IPHONE-0001",
                "hardwareProperties" : { "reality" : "physical", "deviceType" : "iPhone" },
                "connectionProperties" : { "pairingState" : "paired", "tunnelState" : "connected", "transportType" : "wired" },
                "deviceProperties" : { "name" : "Example iPhone", "osVersionNumber" : "27.3" }
              },
              {
                "identifier" : "PHYSICAL-IPAD-0002",
                "hardwareProperties" : { "reality" : "physical", "deviceType" : "iPad" },
                "connectionProperties" : { "pairingState" : "paired", "tunnelState" : "disconnected", "transportType" : "localNetwork" },
                "deviceProperties" : { "name" : "Example iPad", "osVersionNumber" : "27.3" }
              },
              {
                "identifier" : "SIMULATED-DEVICE",
                "hardwareProperties" : { "reality" : "simulated", "deviceType" : "iPhone" },
                "connectionProperties" : { "pairingState" : "paired", "tunnelState" : "connected" },
                "deviceProperties" : { "name" : "Simulated", "osVersionNumber" : "27.2" }
              }
            ]
          }
        }
        """
        let physical = DeviceManager.parsePhysicalDevices(from: Data(deviceCtlJSON.utf8))
        check(physical.count == 2, "devicectl parser returns paired physical iPhones/iPads and skips simulated entries")
        check(physical.first?.name == "Example iPad" && physical.first?.isConnected == false && physical.first?.connectionStatus == "Paired · Wi-Fi", "devicectl parser reports disconnected Wi-Fi status")
        check(physical.last?.name == "Example iPhone" && physical.last?.isConnected == true && physical.last?.connectionStatus == "Connected · USB", "devicectl parser reports connected USB status and OS version")
        // Sorted alphabetically, so Example iPad comes first.
        check(physical.last?.osVersion == "27.3", "devicectl parser reads iOS version")

        check(DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded", searchText: ""), "empty log search matches every line")
        check(DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded", searchText: "store LOADED"), "log search is case-insensitive")
        check(DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded 12 notes", searchText: "pulsenotes 12 notes"), "log search requires every whitespace-separated token")
        check(!DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded", searchText: "pulsenotes error"), "log search rejects lines missing a token")

        let appPlist: [String: Any] = ["CFBundleIdentifier": "com.example.Demo", "CFBundleDisplayName": "Demo App", "CFBundleShortVersionString": "1.2.3"]
        let appData = try PropertyListSerialization.data(fromPropertyList: appPlist, format: .xml, options: 0)
        let parsedApp = DeviceManager.parseInstalledApp(infoPlistData: appData, bundlePath: "/tmp/Demo.app")
        check(parsedApp?.name == "Demo App" && parsedApp?.bundleID == "com.example.Demo" && parsedApp?.version == "1.2.3", "installed app Info.plist parser reads display name, bundle ID and version")
        let systemPlist: [String: Any] = ["CFBundleIdentifier": "com.apple.springboard", "CFBundleName": "SpringBoard"]
        let systemData = try PropertyListSerialization.data(fromPropertyList: systemPlist, format: .xml, options: 0)
        check(DeviceManager.parseInstalledApp(infoPlistData: systemData, bundlePath: "/tmp/SpringBoard.app") == nil, "installed app parser ignores system com.apple bundles")

        let fakeRoot = fm.temporaryDirectory.appendingPathComponent("iosba-apps-\(UUID().uuidString)", isDirectory: true)
        let container = fakeRoot.appendingPathComponent("FAKE-UDID/data/Containers/Bundle/Application/APP-CONTAINER", isDirectory: true)
        let demoBundle = container.appendingPathComponent("Demo.app", isDirectory: true)
        try fm.createDirectory(at: demoBundle, withIntermediateDirectories: true)
        try appData.write(to: demoBundle.appendingPathComponent("Info.plist"))
        let listedApps = DeviceManager.installedApps(udid: "FAKE-UDID", devicesRoot: fakeRoot)
        check(listedApps.count == 1 && listedApps.first?.bundleID == "com.example.Demo", "installed apps scanner reads bundle containers from the simulator data directory")
        try? fm.removeItem(at: fakeRoot)
    } catch {
        check(false, "DeviceManager test fixture error: \(error)")
    }

}

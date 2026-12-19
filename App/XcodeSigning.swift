import Foundation

struct XcodeTeam: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String
    var isLastSelected: Bool
    var profileCount: Int
    let fromProfilesOnly: Bool

    var displayName: String { name.isEmpty ? "Team \(id)" : name }

    var menuTitle: String {
        "\(displayName) · \(id)" + (isLastSelected ? " · last used" : "")
    }
}

struct XcodeSigningProfile: Identifiable, Hashable {
    let url: URL
    let uuid: String
    let name: String
    let teamID: String
    let teamName: String
    let bundleID: String
    let expires: Date
    let deviceCount: Int
    let isExpired: Bool

    var id: String { uuid }

    var appLabel: String {
        if bundleID.isEmpty { return "unknown bundle" }
        return bundleID == "*" ? "any app" : bundleID
    }

    var menuTitle: String {
        var parts = [name, appLabel]
        if isExpired { parts.append("expired") }
        return parts.joined(separator: " — ")
    }
}

struct XcodeSigningInfo {
    let teams: [XcodeTeam]
    let profiles: [XcodeSigningProfile]
    let defaultTeamID: String?

    var activeProfileCount: Int { profiles.filter { !$0.isExpired }.count }
}

enum XcodeSigningReader {
    private static let profileFolders = [
        "Library/Developer/Xcode/UserData/Provisioning Profiles",
        "Library/MobileDevice/Provisioning Profiles",
    ]

    /// Reads teams from Xcode's Accounts settings and installed provisioning
    /// profiles, so signing can be configured without opening Xcode.
    static func scan() -> XcodeSigningInfo {
        let profiles = scanProfiles()
        let (accountTeams, lastSelected) = accountTeams()
        var teams: [XcodeTeam] = []
        var known = Set<String>()

        func profileCount(for teamID: String) -> Int {
            profiles.filter { $0.teamID == teamID }.count
        }

        for var team in accountTeams where known.insert(team.id).inserted {
            team.profileCount = profileCount(for: team.id)
            teams.append(team)
        }
        for profile in profiles where !profile.teamID.isEmpty && !known.contains(profile.teamID) {
            guard profile.teamID.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else { continue }
            known.insert(profile.teamID)
            teams.append(XcodeTeam(
                id: profile.teamID,
                name: profile.teamName,
                kind: "",
                isLastSelected: profile.teamID == lastSelected,
                profileCount: profileCount(for: profile.teamID),
                fromProfilesOnly: true
            ))
        }
        teams.sort { lhs, rhs in
            if lhs.isLastSelected != rhs.isLastSelected { return lhs.isLastSelected }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        var defaultTeam = lastSelected.flatMap { id in teams.first { $0.id == id }?.id }
        if defaultTeam == nil, teams.count == 1 { defaultTeam = teams.first?.id }
        return XcodeSigningInfo(teams: teams, profiles: profiles, defaultTeamID: defaultTeam)
    }

    private static func accountTeams() -> ([XcodeTeam], String?) {
        guard let prefs = UserDefaults(suiteName: "com.apple.dt.Xcode") else { return ([], nil) }
        let last = prefs.string(forKey: "IDEProvisioningTeamManagerLastSelectedTeamID")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = prefs.dictionary(forKey: "IDEProvisioningTeamByIdentifier") ?? [:]
        var result: [XcodeTeam] = []
        var seen = Set<String>()
        for (_, value) in raw {
            let entries: [[String: Any]]
            if let list = value as? [[String: Any]] {
                entries = list
            } else if let dict = value as? [String: Any] {
                entries = [dict]
            } else {
                continue
            }
            for entry in entries {
                guard let id = (entry["teamID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      id.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil,
                      seen.insert(id).inserted else { continue }
                let name = (entry["teamName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let kind = entry["teamType"] as? String ?? ""
                result.append(XcodeTeam(
                    id: id,
                    name: name,
                    kind: kind,
                    isLastSelected: id == last,
                    profileCount: 0,
                    fromProfilesOnly: false
                ))
            }
        }
        return (result, last)
    }

    private static func scanProfiles() -> [XcodeSigningProfile] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var urls: [URL] = []
        for relative in profileFolders {
            let folder = home.appendingPathComponent(relative, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            urls += items.filter { $0.pathExtension.lowercased() == "mobileprovision" }
        }
        var seen = Set<String>()
        var profiles: [XcodeSigningProfile] = []
        for url in urls {
            guard let profile = parseProfile(url), seen.insert(profile.uuid).inserted else { continue }
            profiles.append(profile)
        }
        return profiles.sorted { lhs, rhs in
            if lhs.isExpired != rhs.isExpired { return !lhs.isExpired }
            let byName = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return lhs.bundleID.localizedCaseInsensitiveCompare(rhs.bundleID) == .orderedAscending
        }
    }

    private static func parseProfile(_ url: URL) -> XcodeSigningProfile? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["cms", "-D", "-i", url.path]
        let output = Pipe()
        process.standardOutput = output
        // Discard stderr: an unread Pipe could fill up and block `security`.
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        // security may print a diagnostic before its XML on some macOS versions.
        guard let xmlStart = data.range(of: Data("<?xml".utf8)),
              let xmlEnd = data.range(of: Data("</plist>".utf8), options: .backwards),
              xmlStart.lowerBound < xmlEnd.upperBound,
              let plist = try? PropertyListSerialization.propertyList(from: data[xmlStart.lowerBound..<xmlEnd.upperBound], format: nil) as? [String: Any],
              let uuid = plist["UUID"] as? String, UUID(uuidString: uuid) != nil else { return nil }
        let name = (plist["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? url.deletingPathExtension().lastPathComponent
        let teamID = (plist["TeamIdentifier"] as? [String])?.first ?? ""
        let teamName = plist["TeamName"] as? String ?? ""
        let expires = plist["ExpirationDate"] as? Date ?? .distantPast
        let entitlements = plist["Entitlements"] as? [String: Any]
        let appID = entitlements?["application-identifier"] as? String ?? entitlements?["com.apple.application-identifier"] as? String ?? ""
        var bundle = appID
        if !teamID.isEmpty, bundle.hasPrefix(teamID + ".") {
            bundle = String(bundle.dropFirst(teamID.count + 1))
        }
        let devices = (plist["ProvisionedDevices"] as? [String])?.count ?? 0
        return XcodeSigningProfile(
            url: url,
            uuid: uuid,
            name: name,
            teamID: teamID,
            teamName: teamName,
            bundleID: bundle,
            expires: expires,
            deviceCount: devices,
            isExpired: expires <= Date()
        )
    }
}

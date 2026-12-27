import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import AVFoundation
import Speech

// MARK: - Constants & Paths

let estopFilePath = "/tmp/mac_desktop_mcp_estop.json"
let lastPosFilePath = "/tmp/mac_desktop_mcp_last_pos.json"

// MARK: - JSON Helpers

func outputJSON(_ dict: [String: Any]) -> Never {
    do {
        let data = try JSONSerialization.data(withJSONObject: dict, options: [])
        if let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    } catch {
        print("{\"ok\":false,\"error\":\"JSON serialization failed: \(error.localizedDescription)\"}")
    }
    exit(0)
}

func outputError(_ message: String, extra: [String: Any] = [:]) -> Never {
    var payload: [String: Any] = ["ok": false, "error": message]
    for (k, v) in extra { payload[k] = v }
    outputJSON(payload)
}

func readStdinJSON() -> [String: Any] {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard !data.isEmpty else { return [:] }
    guard let obj = try? JSONSerialization.jsonObject(with: data, options: []),
          let dict = obj as? [String: Any] else {
        outputError("Invalid JSON input on stdin")
    }
    return dict
}

func readJSONFile(_ path: String) -> [String: Any]? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let obj = try? JSONSerialization.jsonObject(with: data, options: []),
          let dict = obj as? [String: Any] else {
        return nil
    }
    return dict
}

func writeJSONFile(_ path: String, _ dict: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: dict, options: []) {
        try? data.write(to: URL(fileURLWithPath: path))
    }
}

// MARK: - Multi-Display Info (Global CoreGraphics Top-Left Coordinates)

struct DisplayEntry {
    let index: Int          // 1-based index matching `screencapture -D`
    let displayID: CGDirectDisplayID
    let isMain: Bool
    let bounds: CGRect      // CG global logical coordinates (top-left origin)
    let scale: Double
}

func getActiveDisplays() -> [DisplayEntry] {
    var count: UInt32 = 0
    CGGetActiveDisplayList(0, nil, &count)
    guard count > 0 else { return [] }

    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetActiveDisplayList(count, &ids, &count)

    let mainID = CGMainDisplayID()
    var entries: [DisplayEntry] = []

    for (idx, did) in ids.enumerated() {
        let bounds = CGDisplayBounds(did)
        let mode = CGDisplayCopyDisplayMode(did)
        let pixelW = Double(mode?.pixelWidth ?? Int(bounds.width))
        let scale = bounds.width > 0 ? (pixelW / Double(bounds.width)) : 1.0
        entries.append(DisplayEntry(
            index: idx + 1,
            displayID: did,
            isMain: did == mainID,
            bounds: bounds,
            scale: (scale * 100).rounded() / 100
        ))
    }
    return entries
}

func currentCGMouseLocation() -> CGPoint {
    if let ev = CGEvent(source: nil) {
        return ev.location
    }
    let mainH = CGDisplayBounds(CGMainDisplayID()).height
    let loc = NSEvent.mouseLocation
    return CGPoint(x: loc.x, y: mainH - loc.y)
}

func getScreenInfo() -> [String: Any] {
    let displays = getActiveDisplays()
    let main = displays.first(where: { $0.isMain }) ?? displays.first
    let mouse = currentCGMouseLocation()

    let screenList: [[String: Any]] = displays.map { d in
        [
            "display_index": d.index,
            "display_id": Int(d.displayID),
            "is_main": d.isMain,
            "x": Int(d.bounds.origin.x),
            "y": Int(d.bounds.origin.y),
            "width": Int(d.bounds.width),
            "height": Int(d.bounds.height),
            "scale": d.scale
        ]
    }

    return [
        "main_width": Int(main?.bounds.width ?? 1440),
        "main_height": Int(main?.bounds.height ?? 900),
        "scale": main?.scale ?? 1.0,
        "mouse_x": Int(mouse.x),
        "mouse_y": Int(mouse.y),
        "display_count": displays.count,
        "displays": screenList
    ]
}

// MARK: - Safety & Emergency Stop

func getEstopState() -> [String: Any] {
    if let d = readJSONFile(estopFilePath), (d["active"] as? Bool) == true {
        return d
    }
    return ["active": false]
}

func setEstop(active: Bool, reason: String) {
    if active {
        writeJSONFile(estopFilePath, [
            "active": true,
            "reason": reason,
            "timestamp": ISO8601DateFormatter().string(from: Date())
        ])
    } else {
        try? FileManager.default.removeItem(atPath: estopFilePath)
        try? FileManager.default.removeItem(atPath: lastPosFilePath)
    }
}

func recordAIMousePosition(_ pt: CGPoint) {
    writeJSONFile(lastPosFilePath, [
        "x": Double(pt.x),
        "y": Double(pt.y),
        "ts": Date().timeIntervalSince1970
    ])
}

func enforceSafetyBeforeAction(checkMouseOverride: Bool = true) {
    let state = getEstopState()
    if (state["active"] as? Bool) == true {
        let reason = (state["reason"] as? String) ?? "Emergency stop active"
        outputError(
            "Emergency stop is active (\(reason)). Call clear_emergency_stop after confirming with the user.",
            extra: ["emergency_stop": true, "estop_state": state]
        )
    }

    if checkMouseOverride, let last = readJSONFile(lastPosFilePath),
       let lx = last["x"] as? Double,
       let ly = last["y"] as? Double,
       let ts = last["ts"] as? Double {
        let age = Date().timeIntervalSince1970 - ts
        if age >= 0 && age <= 2.5 {
            let cur = currentCGMouseLocation()
            let dist = hypot(Double(cur.x) - lx, Double(cur.y) - ly)
            if dist > 90.0 {
                let msg = "Physical mouse movement detected (\(Int(dist))pt deviation from last AI cursor position)"
                setEstop(active: true, reason: msg)
                NSSound.beep()
                outputError(
                    "Emergency stop triggered automatically: \(msg). Pause and check with the user before calling clear_emergency_stop.",
                    extra: ["emergency_stop": true, "deviation_pt": Int(dist)]
                )
            }
        }
    }
}

func cmdGetSafetyStatus(_ args: [String: Any]) {
    let state = getEstopState()
    outputJSON([
        "ok": true,
        "emergency_stop": (state["active"] as? Bool) ?? false,
        "estop_state": state,
        "mouse": [
            "x": Int(currentCGMouseLocation().x),
            "y": Int(currentCGMouseLocation().y)
        ]
    ])
}

func cmdTriggerEstop(_ args: [String: Any]) {
    let reason = (args["reason"] as? String) ?? "Triggered manually"
    setEstop(active: true, reason: reason)
    NSSound.beep()
    outputJSON(["ok": true, "emergency_stop": true, "reason": reason])
}

func cmdClearEstop(_ args: [String: Any]) {
    setEstop(active: false, reason: "")
    outputJSON(["ok": true, "emergency_stop": false])
}

// Background watcher: Double-Esc within 0.6s triggers emergency stop immediately
final class EstopWatcherState {
    var lastEscTime: TimeInterval = 0
}
let estopWatcherState = EstopWatcherState()

func cmdWatchEmergencyStop(_ args: [String: Any]) {
    guard AXIsProcessTrusted() else {
        fputs("Accessibility permission required for double-Esc emergency stop watcher.\n", stderr)
        exit(1)
    }

    let mask = (1 << CGEventType.keyDown.rawValue)
    guard let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .listenOnly,
        eventsOfInterest: CGEventMask(mask),
        callback: { _, type, event, _ in
            if type == .keyDown {
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                if keyCode == 53 { // Escape
                    let now = Date().timeIntervalSince1970
                    if now - estopWatcherState.lastEscTime <= 0.6 {
                        setEstop(active: true, reason: "Double-Escape hotkey pressed by user")
                        NSSound.beep()
                        estopWatcherState.lastEscTime = 0
                    } else {
                        estopWatcherState.lastEscTime = now
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        },
        userInfo: nil
    ) else {
        fputs("Failed to create CGEventTap for emergency stop watcher.\n", stderr)
        exit(1)
    }

    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    CFRunLoopRun()
    exit(0)
}

// MARK: - Permissions & Onboarding

func cmdCheckPermissions(_ args: [String: Any]) {
    let prompt = (args["prompt"] as? Bool) ?? false
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
    let axTrusted = AXIsProcessTrustedWithOptions(options)
    let screenAccess = CGPreflightScreenCaptureAccess()
    if prompt && !screenAccess {
        _ = CGRequestScreenCaptureAccess()
    }

    let micStatus: String = {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not_determined"
        @unknown default: return "unknown"
        }
    }()

    let speechStatus: String = {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not_determined"
        @unknown default: return "unknown"
        }
    }()

    outputJSON([
        "ok": true,
        "accessibility": axTrusted,
        "screen_recording": screenAccess,
        "microphone": micStatus,
        "speech_recognition": speechStatus,
        "emergency_stop": (getEstopState()["active"] as? Bool) ?? false,
        "screen": getScreenInfo()
    ])
}

func cmdOpenPermissionSettings(_ args: [String: Any]) {
    let pane = ((args["pane"] as? String) ?? "accessibility").lowercased()
    let urlString: String
    switch pane {
    case "screen", "screen_recording", "screen_capture":
        urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    case "microphone", "mic":
        urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    case "speech", "speech_recognition", "voice":
        urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
    default:
        urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    }

    guard let url = URL(string: urlString) else {
        outputError("Invalid preference URL")
    }
    let opened = NSWorkspace.shared.open(url)
    outputJSON(["ok": opened, "pane": pane, "url": urlString])
}

// MARK: - Windows & Apps

func cmdListWindows(_ args: [String: Any]) {
    let onlyOnScreen = (args["on_screen_only"] as? Bool) ?? true
    let options: CGWindowListOption = onlyOnScreen
        ? [.optionOnScreenOnly, .excludeDesktopElements]
        : [.excludeDesktopElements]

    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
        outputError("Failed to query CGWindowListCopyWindowInfo")
    }

    let frontApp = NSWorkspace.shared.frontmostApplication
    var windows: [[String: Any]] = []

    for w in list {
        let layer = (w[kCGWindowLayer as String] as? Int) ?? 0
        if layer != 0 { continue }
        guard let boundsDict = w[kCGWindowBounds as String] as? [String: Any] else { continue }
        let x = (boundsDict["X"] as? Double) ?? 0
        let y = (boundsDict["Y"] as? Double) ?? 0
        let width = (boundsDict["Width"] as? Double) ?? 0
        let height = (boundsDict["Height"] as? Double) ?? 0
        if width < 50 || height < 50 { continue }

        let owner = (w[kCGWindowOwnerName as String] as? String) ?? ""
        let title = (w[kCGWindowName as String] as? String) ?? ""
        let pid = (w[kCGWindowOwnerPID as String] as? Int) ?? 0
        let wid = (w[kCGWindowNumber as String] as? Int) ?? 0

        windows.append([
            "window_id": wid,
            "app": owner,
            "title": title,
            "pid": pid,
            "is_frontmost": pid == Int(frontApp?.processIdentifier ?? -1),
            "bounds": ["x": Int(x), "y": Int(y), "width": Int(width), "height": Int(height)]
        ])
    }

    outputJSON([
        "ok": true,
        "frontmost_app": frontApp?.localizedName ?? "",
        "frontmost_pid": Int(frontApp?.processIdentifier ?? -1),
        "windows": windows,
        "screen": getScreenInfo()
    ])
}

func cmdOpenOrFocusApp(_ args: [String: Any]) {
    guard let appName = args["app_name"] as? String, !appName.isEmpty else {
        outputError("Missing app_name")
    }

    let running = NSWorkspace.shared.runningApplications
    if let match = running.first(where: {
        ($0.localizedName?.caseInsensitiveCompare(appName) == .orderedSame) ||
        ($0.bundleIdentifier?.caseInsensitiveCompare(appName) == .orderedSame)
    }) {
        match.activate(options: [.activateAllWindows])
        usleep(250_000)
        outputJSON([
            "ok": true,
            "action": "focused",
            "app": match.localizedName ?? appName,
            "pid": Int(match.processIdentifier)
        ])
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    proc.arguments = ["-a", appName]
    let errPipe = Pipe()
    proc.standardError = errPipe
    do {
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            outputError("Failed to open app '\(appName)': \(errText.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        usleep(500_000)
        outputJSON([
            "ok": true,
            "action": "launched",
            "app": appName
        ])
    } catch {
        outputError("Error launching app: \(error.localizedDescription)")
    }
}

// MARK: - Multi-Display Screenshot (with global coordinate grid overlay)

func drawCoordinateGrid(on image: NSImage, logicalSize: CGSize, origin: CGPoint) -> NSImage {
    let outImage = NSImage(size: logicalSize)
    outImage.lockFocus()
    image.draw(in: NSRect(origin: .zero, size: logicalSize),
               from: NSRect(origin: .zero, size: image.size),
               operation: .copy,
               fraction: 1.0)

    let step: CGFloat = 100
    let lineColor = NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.35)
    let textBg = NSColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.65)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .bold),
        .foregroundColor: NSColor.white
    ]

    lineColor.setStroke()
    let path = NSBezierPath()
    path.lineWidth = 1.0

    var x: CGFloat = step
    while x < logicalSize.width {
        path.move(to: NSPoint(x: x, y: 0))
        path.line(to: NSPoint(x: x, y: logicalSize.height))
        x += step
    }
    var y: CGFloat = step
    while y < logicalSize.height {
        let appKitY = logicalSize.height - y
        path.move(to: NSPoint(x: 0, y: appKitY))
        path.line(to: NSPoint(x: logicalSize.width, y: appKitY))
        y += step
    }
    path.stroke()

    x = step
    while x < logicalSize.width {
        let globalX = Int(origin.x + x)
        let label = "\(globalX)" as NSString
        let sz = label.size(withAttributes: attrs)
        let rect = NSRect(x: x + 2, y: logicalSize.height - sz.height - 4, width: sz.width + 4, height: sz.height + 2)
        textBg.setFill()
        rect.fill()
        label.draw(at: NSPoint(x: rect.origin.x + 2, y: rect.origin.y + 1), withAttributes: attrs)
        x += step
    }

    y = step
    while y < logicalSize.height {
        let globalY = Int(origin.y + y)
        let appKitY = logicalSize.height - y
        let label = "\(globalY)" as NSString
        let sz = label.size(withAttributes: attrs)
        let rect = NSRect(x: 4, y: appKitY - sz.height - 2, width: sz.width + 4, height: sz.height + 2)
        textBg.setFill()
        rect.fill()
        label.draw(at: NSPoint(x: rect.origin.x + 2, y: rect.origin.y + 1), withAttributes: attrs)
        y += step
    }

    outImage.unlockFocus()
    return outImage
}

func cmdScreenshot(_ args: [String: Any]) {
    let outputPath = (args["output_path"] as? String) ?? "/tmp/mac_desktop_screenshot.png"
    let windowId = args["window_id"] as? Int
    let displayIndex = (args["display_index"] as? Int) ?? 1
    let showGrid = (args["grid"] as? Bool) ?? false
    let maxWidth = (args["max_width"] as? Int) ?? 1280

    let displays = getActiveDisplays()
    let targetDisplay = displays.first(where: { $0.index == displayIndex }) ?? displays.first

    let rawPath = outputPath + ".raw.png"
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    var scArgs = ["-x", "-t", "png"]
    if let wid = windowId {
        scArgs.append(contentsOf: ["-l", "\(wid)"])
    } else if let td = targetDisplay {
        scArgs.append(contentsOf: ["-D", "\(td.index)"])
    }
    scArgs.append(rawPath)
    proc.arguments = scArgs

    let errPipe = Pipe()
    proc.standardError = errPipe
    do {
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            outputError("screencapture failed (check Screen Recording permission): \(errText)")
        }
    } catch {
        outputError("Failed to run screencapture: \(error.localizedDescription)")
    }

    guard let rawImage = NSImage(contentsOfFile: rawPath) else {
        outputError("Failed to load captured image from \(rawPath)")
    }
    try? FileManager.default.removeItem(atPath: rawPath)

    let origin: CGPoint
    let logicalW: CGFloat
    let logicalH: CGFloat
    let scale = CGFloat(targetDisplay?.scale ?? 1.0)

    if windowId == nil, let td = targetDisplay {
        origin = td.bounds.origin
        logicalW = td.bounds.width
        logicalH = td.bounds.height
    } else {
        origin = .zero
        logicalW = rawImage.size.width / max(1.0, scale)
        logicalH = rawImage.size.height / max(1.0, scale)
    }

    let workingImage = showGrid
        ? drawCoordinateGrid(on: rawImage, logicalSize: CGSize(width: logicalW, height: logicalH), origin: origin)
        : rawImage

    let targetW = min(CGFloat(maxWidth), logicalW)
    let ratio = targetW / max(1.0, logicalW)
    let targetH = max(1, (logicalH * ratio).rounded())

    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(targetW),
        pixelsHigh: Int(targetH),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        outputError("Failed to allocate bitmap")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    workingImage.draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH),
                      from: NSRect(origin: .zero, size: workingImage.size),
                      operation: .copy,
                      fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
        outputError("Failed to encode PNG")
    }

    do {
        try pngData.write(to: URL(fileURLWithPath: outputPath))
    } catch {
        outputError("Failed to write PNG: \(error.localizedDescription)")
    }

    outputJSON([
        "ok": true,
        "path": outputPath,
        "display_index": targetDisplay?.index ?? 1,
        "origin_x": Int(origin.x),
        "origin_y": Int(origin.y),
        "logical_width": Int(logicalW),
        "logical_height": Int(logicalH),
        "image_width": Int(targetW),
        "image_height": Int(targetH),
        "grid": showGrid,
        "note": "Use global logical coordinates (\(Int(origin.x))..\(Int(origin.x + logicalW)), \(Int(origin.y))..\(Int(origin.y + logicalH))) for mouse_click/move/scroll."
    ])
}

// MARK: - Accessibility UI Tree

func axAttr(_ el: AXUIElement, _ attr: String) -> AnyObject? {
    var value: AnyObject?
    let err = AXUIElementCopyAttributeValue(el, attr as CFString, &value)
    return err == .success ? value : nil
}

func axString(_ el: AXUIElement, _ attr: String) -> String {
    if let s = axAttr(el, attr) as? String {
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return ""
}

func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let posVal = axAttr(el, kAXPositionAttribute),
          let sizeVal = axAttr(el, kAXSizeAttribute) else {
        return nil
    }
    var pt = CGPoint.zero
    var sz = CGSize.zero
    guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
          AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
        return nil
    }
    return CGRect(origin: pt, size: sz)
}

func cmdGetUIElements(_ args: [String: Any]) {
    guard AXIsProcessTrusted() else {
        outputError("Accessibility permission not granted. Call open_permission_settings(pane='accessibility') to grant it.")
    }

    let maxDepth = (args["max_depth"] as? Int) ?? 6
    let maxElements = (args["max_elements"] as? Int) ?? 120
    let filterText = ((args["filter"] as? String) ?? "").lowercased()
    let appName = args["app_name"] as? String

    var targetApp: NSRunningApplication? = NSWorkspace.shared.frontmostApplication
    if let name = appName, !name.isEmpty {
        targetApp = NSWorkspace.shared.runningApplications.first(where: {
            ($0.localizedName?.caseInsensitiveCompare(name) == .orderedSame) ||
            ($0.bundleIdentifier?.caseInsensitiveCompare(name) == .orderedSame)
        })
    }
    guard let app = targetApp else {
        outputError("Target application not found")
    }

    let appEl = AXUIElementCreateApplication(app.processIdentifier)
    var rootEl: AXUIElement = appEl
    if let focusedWin = axAttr(appEl, kAXFocusedWindowAttribute) {
        rootEl = focusedWin as! AXUIElement
    } else if let wins = axAttr(appEl, kAXWindowsAttribute) as? [AXUIElement], let first = wins.first {
        rootEl = first
    }

    let interestingRoles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXStaticText", "AXLink",
        "AXMenuItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox",
        "AXRadioButton", "AXTabGroup", "AXTab", "AXSlider", "AXComboBox",
        "AXSearchField", "AXCell", "AXRow", "AXImage", "AXDisclosureTriangle",
        "AXSegmentedControl", "AXToolbar"
    ]

    var results: [[String: Any]] = []

    func traverse(_ el: AXUIElement, depth: Int) {
        if depth > maxDepth || results.count >= maxElements { return }

        let role = axString(el, kAXRoleAttribute)
        let title = axString(el, kAXTitleAttribute)
        let desc = axString(el, kAXDescriptionAttribute)
        let val = axString(el, kAXValueAttribute)
        let label = !title.isEmpty ? title : (!desc.isEmpty ? desc : val)

        if let frame = axFrame(el), frame.width > 1, frame.height > 1 {
            let isInteresting = interestingRoles.contains(role) || !label.isEmpty
            if isInteresting {
                let combined = "\(role) \(title) \(desc) \(val)".lowercased()
                if filterText.isEmpty || combined.contains(filterText) {
                    var item: [String: Any] = [
                        "role": role,
                        "center_x": Int(frame.midX),
                        "center_y": Int(frame.midY),
                        "width": Int(frame.width),
                        "height": Int(frame.height)
                    ]
                    if !title.isEmpty { item["title"] = String(title.prefix(120)) }
                    if !desc.isEmpty && desc != title { item["description"] = String(desc.prefix(120)) }
                    if !val.isEmpty && val != title { item["value"] = String(val.prefix(120)) }
                    results.append(item)
                }
            }
        }

        if let children = axAttr(el, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children {
                if results.count >= maxElements { break }
                traverse(child, depth: depth + 1)
            }
        }
    }

    traverse(rootEl, depth: 0)

    outputJSON([
        "ok": true,
        "app": app.localizedName ?? "",
        "pid": Int(app.processIdentifier),
        "count": results.count,
        "elements": results
    ])
}

// MARK: - Mouse Events

func parseModifierFlags(_ mods: [String]) -> CGEventFlags {
    var flags: CGEventFlags = []
    for m in mods {
        switch m.lowercased() {
        case "cmd", "command", "meta", "super": flags.insert(.maskCommand)
        case "shift": flags.insert(.maskShift)
        case "alt", "opt", "option": flags.insert(.maskAlternate)
        case "ctrl", "control": flags.insert(.maskControl)
        default: break
        }
    }
    return flags
}

func cmdMouseMove(_ args: [String: Any]) {
    enforceSafetyBeforeAction()
    guard let x = args["x"] as? Double, let y = args["y"] as? Double else {
        outputError("Missing x or y")
    }
    let pt = CGPoint(x: x, y: y)
    if let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
        ev.post(tap: .cghidEventTap)
    }
    recordAIMousePosition(pt)
    outputJSON(["ok": true, "x": Int(x), "y": Int(y)])
}

func cmdMouseClick(_ args: [String: Any]) {
    enforceSafetyBeforeAction()
    guard let x = args["x"] as? Double, let y = args["y"] as? Double else {
        outputError("Missing x or y")
    }
    let buttonStr = ((args["button"] as? String) ?? "left").lowercased()
    let clicks = max(1, min(3, (args["clicks"] as? Int) ?? 1))
    let mods = (args["modifiers"] as? [String]) ?? []
    let flags = parseModifierFlags(mods)
    let pt = CGPoint(x: x, y: y)

    let (btn, downType, upType): (CGMouseButton, CGEventType, CGEventType) = {
        switch buttonStr {
        case "right": return (.right, .rightMouseDown, .rightMouseUp)
        case "middle": return (.center, .otherMouseDown, .otherMouseUp)
        default: return (.left, .leftMouseDown, .leftMouseUp)
        }
    }()

    if let moveEv = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: btn) {
        moveEv.post(tap: .cghidEventTap)
        usleep(40_000)
    }

    for i in 1...clicks {
        if let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: pt, mouseButton: btn),
           let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: pt, mouseButton: btn) {
            down.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            if !flags.isEmpty {
                down.flags = flags
                up.flags = flags
            }
            down.post(tap: .cghidEventTap)
            usleep(35_000)
            up.post(tap: .cghidEventTap)
            if i < clicks { usleep(50_000) }
        }
    }

    recordAIMousePosition(pt)
    outputJSON(["ok": true, "x": Int(x), "y": Int(y), "button": buttonStr, "clicks": clicks])
}

func cmdMouseDrag(_ args: [String: Any]) {
    enforceSafetyBeforeAction()
    guard let fx = args["from_x"] as? Double, let fy = args["from_y"] as? Double,
          let tx = args["to_x"] as? Double, let ty = args["to_y"] as? Double else {
        outputError("Missing from_x, from_y, to_x, to_y")
    }
    let duration = max(0.05, min(3.0, (args["duration"] as? Double) ?? 0.3))
    let steps = max(5, Int(duration * 60))
    let start = CGPoint(x: fx, y: fy)
    let end = CGPoint(x: tx, y: ty)

    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: start, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(30_000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(30_000)

    let stepSleep = UInt32((duration * 1_000_000.0) / Double(steps))
    for i in 1...steps {
        let t = Double(i) / Double(steps)
        let cur = CGPoint(x: fx + (tx - fx) * t, y: fy + (ty - fy) * t)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: cur, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(stepSleep)
    }

    CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: end, mouseButton: .left)?.post(tap: .cghidEventTap)
    recordAIMousePosition(end)
    outputJSON(["ok": true, "from": [Int(fx), Int(fy)], "to": [Int(tx), Int(ty)]])
}

func cmdMouseScroll(_ args: [String: Any]) {
    enforceSafetyBeforeAction()
    let dx = Int32((args["delta_x"] as? Int) ?? 0)
    let dy = Int32((args["delta_y"] as? Int) ?? -3)
    if let x = args["x"] as? Double, let y = args["y"] as? Double {
        let pt = CGPoint(x: x, y: y)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(30_000)
        recordAIMousePosition(pt)
    }
    if let ev = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) {
        ev.post(tap: .cghidEventTap)
    }
    outputJSON(["ok": true, "delta_x": Int(dx), "delta_y": Int(dy)])
}

// MARK: - Keyboard & Clipboard

let keyCodeMap: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
    "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
    "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "enter": 36, "return": 36,
    "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45,
    "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "backspace": 51, "delete": 51,
    "escape": 53, "esc": 53, "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96,
    "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
    "left": 123, "right": 124, "down": 125, "up": 126
]

func postKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
    if let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
       let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
        if !flags.isEmpty {
            down.flags = flags
            up.flags = flags
        }
        down.post(tap: .cghidEventTap)
        usleep(25_000)
        up.post(tap: .cghidEventTap)
    }
}

func cmdPressHotkey(_ args: [String: Any]) {
    enforceSafetyBeforeAction(checkMouseOverride: false)
    guard let keys = args["keys"] as? [String], !keys.isEmpty else {
        outputError("Missing keys array, e.g. [\"cmd\", \"c\"]")
    }
    var mods: [String] = []
    var mainKey: String? = nil
    for k in keys {
        let lower = k.lowercased()
        if ["cmd", "command", "meta", "super", "shift", "alt", "opt", "option", "ctrl", "control"].contains(lower) {
            mods.append(lower)
        } else {
            mainKey = lower
        }
    }
    guard let mk = mainKey, let code = keyCodeMap[mk] else {
        outputError("Unsupported key in hotkey: \(keys)")
    }
    postKey(code, flags: parseModifierFlags(mods))
    outputJSON(["ok": true, "keys": keys])
}

func pasteText(_ text: String, pressEnter: Bool) {
    let pb = NSPasteboard.general
    let previous = pb.string(forType: .string)

    pb.clearContents()
    pb.setString(text, forType: .string)
    usleep(40_000)

    postKey(9, flags: .maskCommand) // Cmd+V
    usleep(80_000)

    if pressEnter {
        postKey(36, flags: [])
        usleep(40_000)
    }

    if let prev = previous {
        pb.clearContents()
        pb.setString(prev, forType: .string)
    }
}

func cmdTypeText(_ args: [String: Any]) {
    enforceSafetyBeforeAction(checkMouseOverride: false)
    guard let text = args["text"] as? String else {
        outputError("Missing text")
    }
    let pressEnter = (args["press_enter"] as? Bool) ?? false
    pasteText(text, pressEnter: pressEnter)
    outputJSON(["ok": true, "length": text.count, "press_enter": pressEnter])
}

func cmdGetClipboard(_ args: [String: Any]) {
    let text = NSPasteboard.general.string(forType: .string) ?? ""
    outputJSON(["ok": true, "text": text])
}

func cmdSetClipboard(_ args: [String: Any]) {
    guard let text = args["text"] as? String else {
        outputError("Missing text")
    }
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
    outputJSON(["ok": true, "length": text.count])
}

// MARK: - Native Local Voice Recognition (Zero API Cost)

final class VoiceSession: @unchecked Sendable {
    var transcript: String = ""
    var lastUpdate: Date = Date()
    var finished: Bool = false
    var errorMsg: String? = nil
    let lock = NSLock()
}

func cmdListenVoice(_ args: [String: Any]) {
    let maxDuration = max(2.0, min(30.0, (args["duration_seconds"] as? Double) ?? 8.0))
    let silenceTimeout = max(0.8, min(5.0, (args["silence_timeout"] as? Double) ?? 1.8))
    let localeId = (args["locale"] as? String) ?? "zh-CN"
    let autoType = (args["auto_type"] as? Bool) ?? false
    let autoEnter = (args["auto_enter"] as? Bool) ?? false

    // Request Speech Recognition authorization if needed
    let authSem = DispatchSemaphore(value: 0)
    var speechAuth = SFSpeechRecognizer.authorizationStatus()
    if speechAuth == .notDetermined {
        SFSpeechRecognizer.requestAuthorization { status in
            speechAuth = status
            authSem.signal()
        }
        _ = authSem.wait(timeout: .now() + 15)
    }
    guard speechAuth == .authorized else {
        outputError("Speech Recognition permission not granted (status=\(speechAuth.rawValue)). Call open_permission_settings(pane='speech') to enable it.")
    }

    // Request Microphone authorization if needed
    let micSem = DispatchSemaphore(value: 0)
    var micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            micGranted = granted
            micSem.signal()
        }
        _ = micSem.wait(timeout: .now() + 15)
    }
    guard micGranted else {
        outputError("Microphone permission not granted. Call open_permission_settings(pane='microphone') to enable it.")
    }

    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId)), recognizer.isAvailable else {
        outputError("Speech recognizer unavailable for locale '\(localeId)'")
    }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    if recognizer.supportsOnDeviceRecognition {
        request.requiresOnDeviceRecognition = true
    }

    let engine = AVAudioEngine()
    let inputNode = engine.inputNode
    let format = inputNode.outputFormat(forBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        request.append(buffer)
    }

    let session = VoiceSession()
    let task = recognizer.recognitionTask(with: request) { result, error in
        session.lock.lock()
        if let res = result {
            let text = res.bestTranscription.formattedString
            if !text.isEmpty && text != session.transcript {
                session.transcript = text
                session.lastUpdate = Date()
            }
            if res.isFinal {
                session.finished = true
            }
        }
        if let err = error {
            session.errorMsg = err.localizedDescription
            session.finished = true
        }
        session.lock.unlock()
    }

    do {
        engine.prepare()
        try engine.start()
        NSSound.beep()
    } catch {
        task.cancel()
        outputError("Failed to start audio engine: \(error.localizedDescription)")
    }

    let start = Date()
    while true {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let now = Date()
        session.lock.lock()
        let isDone = session.finished
        let hasText = !session.transcript.isEmpty
        let idle = now.timeIntervalSince(session.lastUpdate)
        session.lock.unlock()

        if isDone { break }
        if now.timeIntervalSince(start) >= maxDuration { break }
        if hasText && idle >= silenceTimeout { break }
    }

    engine.stop()
    inputNode.removeTap(onBus: 0)
    request.endAudio()
    usleep(250_000)
    task.cancel()

    session.lock.lock()
    let finalText = session.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    let errText = session.errorMsg
    session.lock.unlock()

    if autoType && !finalText.isEmpty {
        pasteText(finalText, pressEnter: autoEnter)
    }

    outputJSON([
        "ok": true,
        "text": finalText,
        "locale": localeId,
        "on_device": recognizer.supportsOnDeviceRecognition,
        "auto_typed": autoType && !finalText.isEmpty,
        "warning": finalText.isEmpty ? (errText ?? "No speech detected") : ""
    ])
}

// MARK: - Main Dispatcher

guard CommandLine.arguments.count >= 2 else {
    outputError("Usage: mac-desktop-helper <command> (JSON args via stdin)")
}

let command = CommandLine.arguments[1]
if command == "watch_emergency_stop" {
    cmdWatchEmergencyStop([:])
}

let args = readStdinJSON()

switch command {
case "check_permissions": cmdCheckPermissions(args)
case "open_permission_settings": cmdOpenPermissionSettings(args)
case "get_safety_status": cmdGetSafetyStatus(args)
case "trigger_emergency_stop": cmdTriggerEstop(args)
case "clear_emergency_stop": cmdClearEstop(args)
case "list_windows": cmdListWindows(args)
case "open_or_focus_app": cmdOpenOrFocusApp(args)
case "screenshot": cmdScreenshot(args)
case "get_ui_elements": cmdGetUIElements(args)
case "mouse_move": cmdMouseMove(args)
case "mouse_click": cmdMouseClick(args)
case "mouse_drag": cmdMouseDrag(args)
case "mouse_scroll": cmdMouseScroll(args)
case "press_hotkey": cmdPressHotkey(args)
case "type_text": cmdTypeText(args)
case "get_clipboard": cmdGetClipboard(args)
case "set_clipboard": cmdSetClipboard(args)
case "listen_voice": cmdListenVoice(args)
default:
    outputError("Unknown command: \(command)")
}

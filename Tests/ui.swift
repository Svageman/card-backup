// Finds and presses things in the running app through macOS's accessibility features.
//   ui has "text"     succeeds if the text is on screen
//   ui press "text"   presses the button with that text
//   ui icon           clicks the top bar icon
//   ui dump           lists what's on screen
import ApplicationServices
import AppKit

let arguments = CommandLine.arguments
guard arguments.count >= 2, let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "local.cardbackup.app" }) else {
    print("Card Backup is not running"); exit(2)
}
let root = AXUIElementCreateApplication(app.processIdentifier)

func get(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func texts(_ element: AXUIElement) -> [String] {
    ["AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue"].compactMap { get(element, $0) as? String }.filter { !$0.isEmpty }
}
func walk(_ element: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
    if visit(element, depth) { return true }
    guard depth < 25 else { return false }
    return ((get(element, "AXChildren") as? [AXUIElement]) ?? []).contains { walk($0, depth + 1, visit) }
}
guard let extras = get(root, "AXExtrasMenuBar") else { print("No top bar icon found"); exit(3) }
let icon = (get(extras as! AXUIElement, "AXChildren") as? [AXUIElement])?.first
let places = ((get(root, "AXWindows") as? [AXUIElement]) ?? []) + [icon].compactMap { $0 }

func find(_ text: String, role: String? = nil) -> AXUIElement? {
    var found: AXUIElement?
    for place in places {
        if walk(place, 0, { element, _ in
            guard texts(element).contains(where: { $0.contains(text) }),
                  role == nil || get(element, "AXRole") as? String == role else { return false }
            found = element
            return true
        }) { break }
    }
    return found
}

switch arguments[1] {
case "has": exit(find(arguments[2]) == nil ? 1 : 0)
case "press":
    guard let button = find(arguments[2], role: "AXButton") else { print("No button: \(arguments[2])"); exit(1) }
    exit(AXUIElementPerformAction(button, "AXPress" as CFString) == .success ? 0 : 1)
case "icon":
    guard let icon else { exit(1) }
    exit(AXUIElementPerformAction(icon, "AXPress" as CFString) == .success ? 0 : 1)
default:
    for place in places {
        _ = walk(place, 0) { element, depth in
            print(String(repeating: "  ", count: depth), get(element, "AXRole") as? String ?? "?", texts(element))
            return false
        }
    }
}

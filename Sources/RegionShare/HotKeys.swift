import AppKit
import Carbon.HIToolbox

/// System-wide keyboard shortcuts. Carbon hot keys need no Accessibility permission.
@MainActor
final class HotKeys {
    enum Command: UInt32, CaseIterable {
        case toggleSharing = 1, togglePause, chooseRegion

        var key: String {
            switch self {
            case .toggleSharing: "s"
            case .togglePause: "p"
            case .chooseRegion: "r"
            }
        }

        fileprivate var keyCode: Int {
            switch self {
            case .toggleSharing: kVK_ANSI_S
            case .togglePause: kVK_ANSI_P
            case .chooseRegion: kVK_ANSI_R
            }
        }
    }

    static let modifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    /// Shortcuts macOS accepted. Another app may already own one.
    private(set) var registered: Set<Command> = []
    private let action: (Command) -> Void

    init(action: @escaping (Command) -> Void) {
        self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let context,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  let command = Command(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            let hotKeys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotKeys.action(command) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)

        for command in Command.allCases {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5253_4852, id: command.rawValue)
            if RegisterEventHotKey(UInt32(command.keyCode), UInt32(controlKey | optionKey | cmdKey), id,
                                   GetApplicationEventTarget(), 0, &reference) == noErr {
                registered.insert(command)
            }
        }
    }
}

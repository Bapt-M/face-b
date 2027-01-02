import FaceBCore
import Foundation

/// Every user action from the menu and the settings view.
@MainActor
public protocol DesktopShellDelegate: AnyObject {
    func shellSend(_ command: PlayerCommand)
    /// The user changed a setting. The app applies it, saves it and pushes it back to the menu and settings model.
    func shellUpdate(_ settings: AppSettings)
    func shellArrangeRoom()
    /// Starts computing the realistic images of the current room, or stops.
    func shellComputeRoom(_ start: Bool)
    /// Asks for a name, then keeps the current arrangement.
    func shellSaveDecor()
    func shellRestoreDecor(_ id: UUID)
    func shellDeleteDecor(_ id: UUID)
    func shellOpenSettings()
    func shellQuit()
}

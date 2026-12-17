import AppKit

func runPasswordTests() throws {
    var options = PasswordOptions()
    options.length = 8
    options.count = 20
    options.symbols = "###\\9🗝"
    options.excluded += "\\"
    for _ in 0..<20 {
        let batch = try PasswordGenerator.generate(options)
        precondition(batch.count == 20)
        for password in batch {
            precondition(password.count == 8 && !password.contains(where: { options.excluded.contains($0) }))
            precondition(password.contains(where: \.isUppercase) && password.contains(where: \.isLowercase))
            precondition(password.contains(where: \.isNumber) && password.contains("#") && !password.contains("🗝"))
        }
    }
    options.classes = [.symbols]
    let one = try PasswordGenerator.generate(options)
    precondition(one.allSatisfy { $0 == "########" })
    precondition(PasswordGenerator.entropy(options) == 0)
    options.classes = []
    do { _ = try PasswordGenerator.generate(options); preconditionFailure("allowed an empty alphabet") }
    catch PasswordError.noClasses {}
    options.classes = [.digits]
    options.excluded = "0123456789"
    do { _ = try PasswordGenerator.generate(options); preconditionFailure("allowed an excluded alphabet") }
    catch PasswordError.emptyClass {}
    options = PasswordOptions()
    options.length = 128
    let long = try PasswordGenerator.generate(options)
    precondition(long[0].count == 128 && PasswordGenerator.entropy(options)! > 128)

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = PasswordClipboard(board)
    precondition(clipboard.copy("test only\nsecond row"))
    precondition(board.string(forType: .string) == "test only\nsecond row")
    precondition(board.types?.contains(.init(rawValue: "org.nspasteboard.ConcealedType")) == true)
    clipboard.clear()
    precondition(board.string(forType: .string) == nil)
    precondition(clipboard.copy("test copy"))
    board.clearContents()
    board.setString("external app content", forType: .string)
    clipboard.clear()
    precondition(board.string(forType: .string) == "external app content")

    let controller = PasswordToolController()
    controller.show()
    let opened = controller.panel
    precondition(opened?.isVisible == true && opened?.sharingType == NSWindow.SharingType.readOnly, "Password tool must allow ordinary window capture")
    controller.show()
    precondition(controller.panel === opened)
    controller.close()
    precondition(controller.panel == nil)
    print("Passed: secure password generation rules, clipboard ownership, and tool window lifecycle.")
}

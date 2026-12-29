import AppKit
import SwiftUI

@main
struct SaunaBarApp: App {
    @State private var vm = SaunaViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(vm: vm)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: vm.menuBarFlameImage)
                    .renderingMode(vm.isSaunaActive ? .original : .template)
                if let temp = vm.menuBarTempText {
                    Text(temp)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)

        Window("MyHarvia — Sign In", id: "sign-in") {
            SignInWindowView(vm: vm)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

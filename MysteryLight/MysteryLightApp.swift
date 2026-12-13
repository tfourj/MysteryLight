//
//  MysteryLightApp.swift
//  MysteryLight
//
//  Created by Taj Tkalec on 13. 12. 2026.
//

import SwiftUI

@main
struct MysteryLightApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

//
//  RaceEngineerApp.swift
//  RaceEngineer
//
//  Created by Kevin Mangubat on 8/13/26.
//

import SwiftUI

@main
@MainActor
struct RaceEngineerApp: App {
    private let compositionRoot = AppCompositionRoot()

    var body: some Scene {
        WindowGroup {
            ConnectionView(compositionRoot: compositionRoot)
                .preferredColorScheme(.dark)
        }
    }
}

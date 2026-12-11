//
//  Deployment.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import Foundation
import SwiftData

@Model
final class Deployment {
    var path: String
    var runAs: String
    var pm2ProcessNames: [String] = []
    var createdAt: Date
    var repo: Repo?
    var server: Server?
    
    init(path: String, runAs: String = "") {
        self.path = path
        self.runAs = runAs
        self.createdAt = .now
    }
}

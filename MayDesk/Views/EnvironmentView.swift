//
//  EnvironmentView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import SwiftUI

struct EnvLocation: Identifiable, Hashable {
    enum Availability: Hashable {
        case ready
        case busy(String)
        case unavailable(String)
    }
    
    let id: String
    let serverName: String
    let host: String
    let path: String?
    let availability: Availability
    
    var isReady: Bool {
        availability == .ready
    }
}

struct EnvironmentView: View {
    let locations: [EnvLocation]
    
    @State private var selection: EnvLocation.ID?
    
    private var selectedLocation: EnvLocation? {
        locations.first { $0.id == selection && $0.isReady }
    }
    
    var body: some View {
        HStack(spacing: 0) {
            locationList
                .frame(width: 260)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    
    private var locationList: some View {
        List(selection: $selection) {
            ForEach(locations) { location in
                LocationRow(location: location)
                    .tag(location.id)
                    .selectionDisabled(!location.isReady)
            }
        }
        .overlay {
            if locations.isEmpty {
                ContentUnavailableView(
                    "There is no server yet",
                    systemImage: "server.rack",
                    description: Text("Add a server from Initialization → Server")
                )
            }
        }
    }
    
    @ViewBuilder
    private var detail: some View {
        if let location = selectedLocation {
            VStack(alignment: .leading, spacing: 4) {
                Text(location.serverName).font(.title3.weight(.semibold))
                Text(location.path ?? "")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ContentUnavailableView(
                "Choose a location",
                systemImage: "key",
                description: Text("Pick a server folder on the left to manage its .env files.")
            )
        }
    }
}

private struct LocationRow: View {
    let location: EnvLocation
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(location.serverName)
                    .fontWeight(.medium)
                    .foregroundStyle(location.isReady ? .primary : .secondary)
                detailText
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
        .pointerStyle(location.isReady ? .link : nil)
    }
    
    @ViewBuilder
    private var icon: some View {
        switch location.availability {
        case .ready:
            Image(systemName: "folder").foregroundStyle(.secondary)
        case .busy:
            ProgressView().controlSize(.mini)
        case .unavailable:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
    
    @ViewBuilder
    private var detailText: some View {
        switch location.availability {
        case .ready:
            Text(location.path ?? "")
                .monospaced()
                .foregroundStyle(.secondary)
                .help(location.path ?? "")
        case .busy(let message):
            Text(message).foregroundStyle(.secondary)
        case .unavailable(let message):
            Text(message).foregroundStyle(.orange).help(message)
        }
    }
}

#Preview {
    EnvironmentView(locations: [
        EnvLocation(id: "1", serverName: "Primary MIFA", host: "10.11.10.11", path: "/var/www/html/api/maydesk-api", availability: .ready),
        EnvLocation(id: "2", serverName: "Staging", host: "10.11.10.12", path: nil, availability: .busy("Scanning…")),
        EnvLocation(id: "3", serverName: "Backup", host: "10.11.10.13", path: nil, availability: .unavailable("Projects path not set"))
    ])
    .frame(width: 800, height: 400)
}

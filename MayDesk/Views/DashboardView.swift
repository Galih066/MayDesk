//
//  DashboardView.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import SwiftUI
import SwiftData

struct DashboardView: View {
    @Query(sort: \Server.createdAt) private var storedServers: [Server]
    
    private var servers: [Server] {
        storedServers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    
    private let columns = [GridItem(.adaptive(minimum: 260), spacing: 16)]
    
    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(servers) { server in
                    ServerCard(server: server)
                }
            }
            .padding()
        }
        .overlay {
            if servers.isEmpty {
                ContentUnavailableView(
                    "There is no server yet",
                    systemImage: "server.rack",
                    description: Text("Add a server from Initialization → Server")
                )
            }
        }
        .navigationTitle("Dashboard")
    }
}

private struct ServerCard: View {
    let server: Server
    
    private var address: String {
        server.port == 22 ? "\(server.username)@\(server.host)" : "\(server.username)@\(server.host):\(server.port)"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .foregroundStyle(.secondary)
                Text(server.name)
                    .font(.headline)
                    .lineLimit(1)
            }
            
            Text(address)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(address)
            
            Spacer(minLength: 12)
            
            if server.useSudo {
                Label("sudo", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .padding(14)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.separator)
        }
    }
}

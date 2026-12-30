import SwiftUI

enum ProcessSortField: String, CaseIterable {
    case name
    case pid
    case cpu
    case memory
    case threads
}

struct ProcessesView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    @State private var searchText = ""
    @State private var sortField: ProcessSortField = .cpu
    @State private var ascending = false
    @State private var selectedPID: Int32?
    @State private var confirmTerminate: ProcessMetric?

    private var filteredProcesses: [ProcessMetric] {
        let base = searchText.trimmingCharacters(in: .whitespaces).isEmpty
            ? store.processes
            : store.processes.filter {
                $0.name.localizedCaseInsensitiveContains(searchText) ||
                "\($0.id)".contains(searchText)
            }

        return base.sorted { lhs, rhs in
            let res: Bool
            switch sortField {
            case .name: res = lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .pid: res = lhs.id < rhs.id
            case .cpu: res = lhs.cpuPercent < rhs.cpuPercent
            case .memory: res = lhs.memoryBytes < rhs.memoryBytes
            case .threads: res = lhs.threads < rhs.threads
            }
            return ascending ? res : !res
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Processos")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textMuted)
                    TextField("Buscar processo ou PID...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textPrimary)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(AppTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(width: 240)
                .background(AppTheme.bgChart)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )

                if !store.isRemote, let pid = selectedPID, let proc = store.processes.first(where: { $0.id == pid }) {
                    Button {
                        confirmTerminate = proc
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.circle")
                            Text("Finalizar")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(AppTheme.thermalHot.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Table header
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    sortHeader("Processo", field: .name, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .hoverHelp(id: "proc-col-name", title: "Nome do Processo", detail: "Clique para ordenar alfabeticamente por nome do aplicativo ou serviço.", accent: AppTheme.cpuPerf)
                    sortHeader("PID", field: .pid, alignment: .trailing)
                        .frame(width: 72, alignment: .trailing)
                        .hoverHelp(id: "proc-col-pid", title: "PID (Process ID)", detail: "Identificador numérico único atribuído pelo kernel do macOS a cada processo.", accent: AppTheme.textSecondary)
                    sortHeader("CPU %", field: .cpu, alignment: .trailing)
                        .frame(width: 90, alignment: .trailing)
                        .hoverHelp(id: "proc-col-cpu", title: "CPU % por Processo", detail: "Medido por núcleo (100% = 1 núcleo cheio). Apps multi-core como Blender podem ultrapassar 100% (ex.: 400% = 4 núcleos cheios).", accent: AppTheme.cpuSuper)
                    sortHeader("Memória", field: .memory, alignment: .trailing)
                        .frame(width: 105, alignment: .trailing)
                        .hoverHelp(id: "proc-col-mem", title: "Memória Residente (RSS)", detail: "Quantidade de RAM física atualmente mantida pelo processo.", accent: AppTheme.memoryPurple)
                    sortHeader("Threads", field: .threads, alignment: .trailing)
                        .frame(width: 72, alignment: .trailing)
                        .hoverHelp(id: "proc-col-threads", title: "Threads", detail: "Número de tarefas paralelas abertas por este processo.", accent: AppTheme.gpuRenderer)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(hex: 0x1D2129))

                Rectangle().fill(AppTheme.borderHairline).frame(height: 1)

                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(filteredProcesses) { proc in
                            let isSelected = selectedPID == proc.id
                            HStack(spacing: 10) {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(cpuBadgeColor(proc.cpuPercent))
                                        .frame(width: 6, height: 6)
                                    Text(proc.name)
                                        .font(.system(size: 12.5, weight: proc.cpuPercent > 10 ? .semibold : .regular))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Text("\(proc.id)")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(AppTheme.textMuted)
                                    .frame(width: 72, alignment: .trailing)

                                Text(Formatters.formatPercent(proc.cpuPercent, decimals: 1))
                                    .font(.system(size: 12, weight: proc.cpuPercent > 10 ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(cpuBadgeColor(proc.cpuPercent))
                                    .frame(width: 90, alignment: .trailing)

                                Text(Formatters.formatBytes(proc.memoryBytes))
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(proc.memoryBytes > 1_073_741_824 ? AppTheme.memoryPurple : AppTheme.textPrimary)
                                    .frame(width: 105, alignment: .trailing)

                                Text("\(proc.threads)")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .frame(width: 72, alignment: .trailing)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(isSelected ? AppTheme.cpuPerf.opacity(0.18) : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedPID = proc.id
                            }
                            .contextMenu {
                                if !store.isRemote {
                                    Button("Finalizar Processo (SIGTERM)") {
                                        confirmTerminate = proc
                                    }
                                }
                            }

                            Rectangle().fill(AppTheme.borderHairline.opacity(0.45)).frame(height: 0.5)
                        }
                    }
                }
            }
            .background(AppTheme.bgChart)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(AppTheme.borderHairline, lineWidth: 1)
            )
        }
        .padding(22)
        .alert("Finalizar processo?", isPresented: Binding(
            get: { confirmTerminate != nil },
            set: { if !$0 { confirmTerminate = nil } }
        )) {
            Button("Cancelar", role: .cancel) { confirmTerminate = nil }
            Button("Finalizar", role: .destructive) {
                if let target = confirmTerminate {
                    _ = store.terminateProcess(pid: target.id)
                    if selectedPID == target.id { selectedPID = nil }
                }
                confirmTerminate = nil
            }
        } message: {
            if let target = confirmTerminate {
                Text("Deseja enviar SIGTERM para \"\(target.name)\" (PID \(target.id))?")
            }
        }
    }

    private func sortHeader(_ title: String, field: ProcessSortField, alignment: Alignment) -> some View {
        Button {
            if sortField == field {
                ascending.toggle()
            } else {
                sortField = field
                ascending = (field == .name)
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(sortField == field ? AppTheme.textPrimary : AppTheme.textSecondary)
                if sortField == field {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AppTheme.cpuPerf)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
        }
        .buttonStyle(.plain)
    }

    private func cpuBadgeColor(_ cpu: Double) -> Color {
        if cpu >= 60 { return AppTheme.thermalHot }
        if cpu >= 25 { return AppTheme.cpuSuper }
        if cpu >= 5 { return AppTheme.cpuPerf }
        return AppTheme.textSecondary
    }
}

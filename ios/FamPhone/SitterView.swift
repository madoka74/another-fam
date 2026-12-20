import SwiftUI
import UIKit

/// 0.14.32 펫시터 화면 (형선님 12/20): 비전 프로를 켜지 않은 동안 패드·모래를 갈아 달라고 펫시터에게 부탁.
/// 서비스는 Sitter.services 표를 그대로 그림 — 새 서비스가 표에 들어오면 이 화면은 고치지 않아도 한 줄이 늘어남.
/// 단추: 누를 수 있으면 값(P)을 보여 주고, 못 누르면 까닭을 그 아래에. 다 찼는지와 관계없이 누르면 늘 갊
struct SitterView: View {
    private var m: PhoneModel { PhoneModel.shared }
    @Environment(\.dismiss) private var dismiss
    @State private var done: [String: Double] = [:]
    @State private var wave = 0

    private let card = Color.white.opacity(0.06)

    private var shown: [Sitter.Service] {
        Sitter.services.filter { s in s.kind.map { m.kinds.contains($0) } ?? true }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    ForEach(shown) { s in row(s) }
                    if shown.isEmpty {
                        Text("지금 부탁할 수 있는 일이 없어요").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 30)
                    }
                    Text("부탁한 일은 비전 프로를 켜면 부탁한 때부터 반영돼요. 비전에서 함께하는 동안은 직접 갈아 주세요.")
                        .font(.footnote).foregroundStyle(.tertiary).multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, 16).padding(.bottom, 20)
            }
            .navigationTitle("펫시터")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 펫시터 그림 + 포인트
    private var header: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.80, blue: 0.62), Color(red: 0.86, green: 0.55, blue: 0.45)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 92, height: 92)
                    .overlay(Image(systemName: "figure.wave").font(.system(size: 46, weight: .medium)).foregroundStyle(.white))
                    .symbolEffect(.bounce, value: wave)
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color(red: 0.45, green: 0.36, blue: 0.70), in: Circle())
                    .overlay(Circle().stroke(Color(red: 0.11, green: 0.11, blue: 0.12), lineWidth: 3))
                    .offset(x: 2, y: 2)
            }
            .padding(.top, 8)
            Text("집을 대신 돌봐 드려요").font(.headline)
            Text("비전 프로를 켜지 않은 동안 펫시터에게 부탁할 수 있어요")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Label("\(m.home.points.formatted())P", systemImage: "star.circle.fill")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(.white.opacity(0.08), in: Capsule())
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.3), value: m.home.points)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 서비스 한 줄
    private func row(_ s: Sitter.Service) -> some View {
        let why = m.sitterBlocked(s)
        let due = Sitter.due(s, m.home)
        let justDone = (done[s.id] ?? 0) > Date().timeIntervalSince1970 - 3
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: justDone ? "checkmark" : s.icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(justDone ? Color.green : (due ? Color.orange : Color.primary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .background((justDone ? Color.green : (due ? Color.orange : Color.white)).opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(s.title).font(.headline)
                        if due && !justDone {
                            Text("다 찼어요").font(.caption2.weight(.bold)).foregroundStyle(.orange)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.orange.opacity(0.15), in: Capsule())
                        }
                    }
                    Text(justDone ? s.done : Sitter.status(s, m.home))
                        .font(.footnote).foregroundStyle(justDone ? Color.green : Color.secondary)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                Button { request(s) } label: {
                    Text("\(s.cost)P").font(.subheadline.weight(.bold).monospacedDigit())
                        .frame(minWidth: 64).padding(.vertical, 9)
                        .background(why == nil ? Color.accentColor : Color.white.opacity(0.08), in: Capsule())
                        .foregroundStyle(why == nil ? Color.white : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(why != nil)
                .accessibilityLabel("\(s.title) 부탁하기, \(s.cost)포인트")
            }
            if let why, !justDone {
                Label(why, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.green.opacity(justDone ? 0.6 : 0), lineWidth: 1.5))
        .animation(.spring(duration: 0.35), value: justDone)
    }

    private func request(_ s: Sitter.Service) {
        guard m.askSitter(s) else { UINotificationFeedbackGenerator().notificationOccurred(.error); return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        done[s.id] = Date().timeIntervalSince1970
        wave += 1
        // 3초 뒤 체크 표시를 거두고 다시 지금 상태로
        Task {
            try? await Task.sleep(nanoseconds: 3_100_000_000)
            done[s.id] = nil
        }
    }
}

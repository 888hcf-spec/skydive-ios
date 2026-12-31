import SwiftUI
import CellUse

// 本地一步指令面板（手机设置里的内部工具，build 83 起文字/轮次
// 模式入口已移除，只保留本地模式；实时语音走开始页主入口）。
struct GlidePanel: View {
    let model: ProbeModel
    @State private var command = "向下滚动"
    @State private var confirm = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("要我做什么？").font(.title2.bold())
            TextField("输入指令", text: $command, axis: .vertical)
                .lineLimit(1...4).focused($editing).textFieldStyle(.roundedBorder)
            HStack {
                ForEach(["向下滚动", "点击通用", "输入 Hello"], id: \.self) { sample in
                    Button(sample) { command = sample }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
            Text("可以输入「向上滚动 / 向下滚动」、「点击」加一个唯一的可见文字标签，或「输入」加文字。输入只接受最多 32 个可打印 ASCII 字符。本地模式下截图只留在这台 iPhone 上。")
                .font(.footnote).foregroundStyle(.secondary)
            Text("先准备好目标 App。开始后在 4 秒内切换过去，回到这里可停止。")
                .font(.callout.bold())
            if let run = model.agentRun {
                Text("\(run.report.runner.status.rawValue.capitalized) · 已接受 \(run.report.runner.acceptedInputCount) 次输入").bold()
                if let reason = run.report.runner.stopReason { Text(reason) }
                Text(model.glideStatus)
                Text("关闭此面板并重新连接后可运行下一个任务。")
            } else {
                Button {
                    editing = false
                    confirm = true
                } label: {
                    Label("开始任务", systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!model.canArmControlDemo
                          || (GlideCommand.local(command) == nil
                              && LabelAgent.label(command) == nil))
                if !model.canArmControlDemo {
                    Text("请回到手机设置完成连接。").foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
        .padding()
        .background(SkydiveTheme.blue.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 22))
        .onDisappear { VoiceSpeaker.shared.stop() }
        .confirmationDialog("允许在下一个 App 里执行一步操作？",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("开始并切换 App") {
                model.armGlide(goal: command, config: nil)
            }
        } message: {
            Text("指令：「\(command)」")
        }
    }
}

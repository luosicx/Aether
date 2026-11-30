import XCTest
import SwiftData
import AetherFoundation
import AetherServices
import AetherDesign
import AetherUI
@testable import Aether

/// Day 16: 端侧推理配置 + ModelProvider.onDevice 元信息单元测试。
@MainActor
final class OnDeviceConfigTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        container = try ModelContainer(
            for: Conversation.self, ChatMessage.self, UserPreference.self, DocumentChunk.self,
            MessageFeedback.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        KeychainManager.shared.backend = InMemoryKeychainBackend()
    }

    override func tearDown() async throws {
        context = nil
        container = nil
        KeychainManager.shared.backend = SystemKeychainBackend()
    }

    // MARK: - 1. 默认配置

    func testDefaultConfig() {
        let config = OnDeviceConfig.default

        XCTAssertEqual(config.enabled, false, "默认 enabled 应为 false")
        XCTAssertEqual(config.autoSwitchOnNetworkLoss, true, "默认 autoSwitchOnNetworkLoss 应为 true")
        XCTAssertEqual(config.maxTokens, 512, "默认 maxTokens 应为 512")
        XCTAssertEqual(config.temperature, 0.7, "默认 temperature 应为 0.7")
        XCTAssertEqual(config.modelName, "Llama-3.2-1B-Instruct-Q4_K_M", "默认 modelName 应为 Llama-3.2-1B-Instruct-Q4_K_M")
    }

    // MARK: - 2. Codable 往返

    func testCodableRoundTrip() throws {
        var original = OnDeviceConfig.default
        original.enabled = true
        original.maxTokens = 1024
        original.temperature = 0.5
        original.modelName = "CustomModel"
        original.expectedSHA256 = "abc123def456"
        original.autoSwitchOnNetworkLoss = false

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(OnDeviceConfig.self, from: data)

        XCTAssertEqual(decoded, original, "Codable 往返后各字段应一致")
    }

    // MARK: - 3. ModelProvider.onDevice 元信息

    func testModelProviderOnDeviceCase() {
        let provider = ModelProvider.onDevice

        XCTAssertEqual(provider.displayName, NSLocalizedString("端侧推理", comment: ""), "displayName 应为 '端侧推理'")
        XCTAssertEqual(provider.defaultChatModel, "llama-3.2-1b-instruct", "defaultChatModel 应为 'llama-3.2-1b-instruct'")
        XCTAssertEqual(provider.keychainAccount, "apikey-ondevice", "keychainAccount 应为 'apikey-ondevice'")
    }

    // MARK: - 补充小缺口测试

    /// 验证 OnDeviceConfig.default 的可选字段与 URL 字段。
    /// 覆盖 OnDeviceConfig.swift 中 modelPath、downloadURL、mirrorDownloadURL、expectedSHA256、downloadSource 的默认值断言。
    func testDefaultConfigOptionalAndURLFields() {
        let config = OnDeviceConfig.default

        // modelPath 默认应为 nil（下载完成后回写）
        XCTAssertNil(config.modelPath, "默认 modelPath 应为 nil")

        // downloadURL 应为非空 https URL
        XCTAssertEqual(config.downloadURL?.scheme, "https", "默认 downloadURL scheme 应为 https")
        XCTAssertFalse(config.downloadURL?.absoluteString.isEmpty ?? true, "默认 downloadURL 不应为空")
        XCTAssertTrue(config.downloadURL?.absoluteString.contains("huggingface.co") ?? false,
                      "默认 downloadURL 应指向 HuggingFace CDN")

        // mirrorDownloadURL 应为非空 https URL
        XCTAssertEqual(config.mirrorDownloadURL?.scheme, "https", "默认 mirrorDownloadURL scheme 应为 https")
        XCTAssertFalse(config.mirrorDownloadURL?.absoluteString.isEmpty ?? true, "默认 mirrorDownloadURL 不应为空")
        XCTAssertTrue(config.mirrorDownloadURL?.absoluteString.contains("modelscope.cn") ?? false,
                      "默认 mirrorDownloadURL 应指向 ModelScope 镜像")

        // expectedSHA256 默认应为空字符串
        XCTAssertEqual(config.expectedSHA256, "", "默认 expectedSHA256 应为空字符串")

        // downloadSource 默认应为 .domestic
        XCTAssertEqual(config.downloadSource, .domestic, "默认 downloadSource 应为 .domestic")
    }

    /// 验证 OnDeviceConfig.default 多次访问返回相等配置（static let 单例语义）。
    func testDefaultConfigStability() {
        let a = OnDeviceConfig.default
        let b = OnDeviceConfig.default
        XCTAssertEqual(a, b, ".default 多次访问应返回相等配置")
        XCTAssertEqual(a.modelPath, b.modelPath)
        XCTAssertEqual(a.downloadURL, b.downloadURL)
        XCTAssertEqual(a.mirrorDownloadURL, b.mirrorDownloadURL)
        XCTAssertEqual(a.expectedSHA256, b.expectedSHA256)
        XCTAssertEqual(a.downloadSource, b.downloadSource)
    }

    /// 验证设置 modelPath 为 file URL 后 Codable 往返应保持一致。
    func testCodableRoundTripWithModelPath() throws {
        var original = OnDeviceConfig.default
        let customModelPath = URL(fileURLWithPath: "/tmp/aether/model.safetensors")
        original.modelPath = customModelPath
        original.enabled = true

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(OnDeviceConfig.self, from: data)

        XCTAssertEqual(decoded.modelPath, customModelPath, "往返后 modelPath 应保持一致")
        XCTAssertEqual(decoded, original, "往返后整体应相等")
    }

    func testOnDeviceUsesStoredGenerationConfig() async throws {
        let key = OnDeviceConfig.userDefaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        var stored = OnDeviceConfig.default
        stored.autoSwitchOnNetworkLoss = false
        stored.maxTokens = 123
        stored.temperature = 0.25
        UserDefaults.standard.set(try JSONEncoder().encode(stored), forKey: key)

        let mock = MockLLMProvider()
        mock.chatChunks = ["端侧回复"]
        let vm = ChatViewModel(client: mock)
        vm.selectedProvider = .onDevice
        let conv = Conversation(title: "测试", systemPrompt: "你是助手")
        context.insert(conv)

        await vm.processMessage("你好", conversation: conv, modelContext: context)

        XCTAssertEqual(mock.capturedConfig?.maxTokens, 123)
        XCTAssertEqual(mock.capturedConfig?.temperature, 0.25)
    }

    func testCloudProviderKeepsDefaultGenerationConfig() async throws {
        try KeychainManager.shared.saveAPIKey("test-key", for: .deepseek)
        let key = OnDeviceConfig.userDefaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        var stored = OnDeviceConfig.default
        stored.autoSwitchOnNetworkLoss = false
        stored.maxTokens = 123
        stored.temperature = 0.25
        UserDefaults.standard.set(try JSONEncoder().encode(stored), forKey: key)

        let mock = MockLLMProvider()
        mock.chatChunks = ["云端回复"]
        let vm = ChatViewModel(client: mock)
        vm.selectedProvider = .deepseek
        let conv = Conversation(title: "测试", systemPrompt: "你是助手")
        context.insert(conv)

        await vm.processMessage("你好", conversation: conv, modelContext: context)

        XCTAssertEqual(mock.capturedConfig?.maxTokens, 2048)
        XCTAssertEqual(mock.capturedConfig?.temperature, 0.7)
    }
}

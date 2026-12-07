import Core
import Foundation
import os
import Testing
import VFS
import VFSTestSupport
@testable import Mount

/// Stands in for NetFS: instead of a system mount it checks that the URL and the in-memory
/// credentials really open the server (a `PROPFIND` over loopback), then reports a fake mount point.
final class FakeMounter: WebDAVMounting {
    private struct State {
        var mounted: Set<URL> = []
        var urls: [URL] = []
        var forcedUnmounts = 0
        var failMount = false
        var busy = false
    }

    /// A lock rather than an actor, because `isMounted` is synchronous in the protocol.
    private let state = OSAllocatedUnfairLock(initialState: State())

    var urls: [URL] {
        state.withLock { $0.urls }
    }

    var forcedUnmounts: Int {
        state.withLock { $0.forcedUnmounts }
    }

    func setFailMount(_ value: Bool) {
        state.withLock { $0.failMount = value }
    }

    func setBusy(_ value: Bool) {
        state.withLock { $0.busy = value }
    }

    /// Simulates Finder's Eject.
    func eject(_ point: URL) {
        _ = state.withLock { $0.mounted.remove(point) }
    }

    func mount(_ url: URL, name: String, user: String, password: String) async throws -> URL {
        let fail = state.withLock { state in
            state.urls.append(url)
            return state.failMount
        }
        guard !fail else { throw MountError.mountFailed(name: name, status: 2) }
        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.setValue("0", forHTTPHeaderField: "Depth")
        let token = Data("\(user):\(password)".utf8).base64EncodedString()
        request.setValue("Basic " + token, forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 207 else { throw MountError.mountFailed(
            name: name,
            status: 1
        ) }
        let point = URL(fileURLWithPath: "/Volumes/\(name)-\(UUID().uuidString.prefix(4))")
        _ = state.withLock { $0.mounted.insert(point) }
        return point
    }

    func unmount(_ mountPoint: URL, name: String, force: Bool) async throws {
        try state.withLock { state in
            if state.busy, !force {
                throw MountError.busy(name: name)
            }
            if force {
                state.forcedUnmounts += 1
            }
            state.mounted.remove(mountPoint)
        }
    }

    func isMounted(_ mountPoint: URL) -> Bool {
        state.withLock { $0.mounted.contains(mountPoint) }
    }
}

struct MountServiceTests {
    @Test func mountListAndUnmount() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let mounter = FakeMounter()
        let service = MountService(mounter: mounter)
        let volume = try await service.mount(provider, root: VFSPath("/docs"), name: "docs")
        #expect(volume.name == "docs")
        #expect(try volume.contains(VFSPath("/docs/sub"), of: provider.id))
        #expect(try !volume.contains(VFSPath("/other"), of: provider.id))
        #expect(await service.volumes == [volume])
        let url = try #require(mounter.urls.first)
        #expect(url.host() == "127.0.0.1" && url.user() == nil && url.password() == nil, "no credentials in the URL")

        await #expect(throws: MountError.alreadyMounted(name: "docs")) {
            try await service.mount(provider, root: VFSPath("/docs"), name: "docs")
        }

        try await service.unmount(volume.id)
        #expect(await service.volumes.isEmpty)
        // The server is stopped: the old URL no longer answers.
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        await #expect(throws: (any Error).self) {
            _ = try await URLSession(configuration: .ephemeral).data(for: request)
        }
    }

    @Test func failedMountStopsTheServer() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let mounter = FakeMounter()
        mounter.setFailMount(true)
        let service = MountService(mounter: mounter)
        await #expect(throws: MountError.self) { try await service.mount(provider, root: .root, name: "x") }
        #expect(await service.volumes.isEmpty)
        let url = try #require(mounter.urls.first)
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        await #expect(throws: (any Error).self) {
            _ = try await URLSession(configuration: .ephemeral).data(for: request)
        }
    }

    @Test func busyVolumeStaysUnlessForced() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let mounter = FakeMounter()
        let service = MountService(mounter: mounter)
        let volume = try await service.mount(provider, root: .root, name: "Remote")
        mounter.setBusy(true)
        await #expect(throws: MountError.busy(name: "Remote")) { try await service.unmount(volume.id) }
        #expect(await service.volumes.count == 1)
        await service.unmountAll()
        #expect(await service.volumes.isEmpty)
        #expect(mounter.forcedUnmounts == 1)
    }

    @Test func pruneForgetsEjectedVolumes() async throws {
        let provider = try await TestHTTP.sampleProvider()
        let mounter = FakeMounter()
        let service = MountService(mounter: mounter)
        let first = try await service.mount(provider, root: .root, name: "A")
        let second = try await service.mount(provider, root: VFSPath("/docs"), name: "B")
        mounter.eject(first.mountPoint)
        #expect(await service.pruneUnmounted() == [second])
        await service.unmountAll(of: provider.id)
        #expect(await service.volumes.isEmpty)
    }

    @Test func volumeNamesAreCleaned() {
        #expect(MountService.volumeName(from: "a/b:c") == "a-b-c")
        #expect(MountService.volumeName(from: "..hidden") == "hidden")
        #expect(MountService.volumeName(from: "  ") == "DualPane")
        #expect(MountService.volumeName(from: String(repeating: "x", count: 100)).count == 64)
        #expect(MountService.volumeName(from: "Фото & Co") == "Фото & Co")
    }
}

import Core
import Foundation
import Mount
import os
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Records mounts instead of performing them: no system mount in tests.
private final class RecordingMounter: WebDAVMounting {
    private let state = OSAllocatedUnfairLock(initialState: (mounted: Set<URL>(), fail: false))

    func setFailing() {
        state.withLock { $0.fail = true }
    }

    func mount(_: URL, name: String, user _: String, password _: String) async throws -> URL {
        let point = URL(fileURLWithPath: "/Volumes/\(name)")
        try state.withLock { state in
            if state.fail {
                throw MountError.mountFailed(name: name, status: 64)
            }
            state.mounted.insert(point)
        }
        return point
    }

    func unmount(_ mountPoint: URL, name _: String, force _: Bool) async throws {
        _ = state.withLock { $0.mounted.remove(mountPoint) }
    }

    func isMounted(_ mountPoint: URL) -> Bool {
        state.withLock { $0.mounted.contains(mountPoint) }
    }
}

@MainActor
struct MountUITests {
    private let remote = InMemoryProvider(id: ProviderID("remote"))
    private let local = InMemoryProvider(id: ProviderID("local"))
    private let mounter = RecordingMounter()

    private func makeWindow() async throws -> DualPaneViewModel {
        try await remote.makeDirectory(VFSPath("/photos"))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: remote, path: VFSPath("/photos")),
            right: PaneViewModel(provider: local, path: .root)
        )
        window.fileURLProvider = local
        window.mounts = MountsModel(service: MountService(mounter: mounter), watchesVolumes: false)
        return window
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test func mountAndUnmountTheActivePane() async throws {
        let window = try await makeWindow()
        var opened: [URL] = []
        window.mountOpener = { opened.append($0) }
        #expect(window.canPerform(.mountInFinder))
        #expect(!window.canPerform(.unmountFromFinder))

        window.perform(.mountInFinder)
        try await waitFor { window.activeMount != nil }
        #expect(window.activeMount?.name == "photos")
        #expect(opened == [URL(fileURLWithPath: "/Volumes/photos")])
        #expect(!window.canPerform(.mountInFinder), "already mounted")
        #expect(window.canPerform(.unmountFromFinder))

        window.perform(.unmountFromFinder)
        try await waitFor { window.mounts?.volumes.isEmpty == true }
        #expect(window.activeMount == nil)
    }

    @Test func localPanesAndWindowsWithoutMountsCantMount() async throws {
        let window = try await makeWindow()
        window.activate(.right)
        #expect(!window.canPerform(.mountInFinder), "a local folder is already in Finder")
        window.activate(.left)
        window.mounts = nil
        #expect(!window.canPerform(.mountInFinder))
    }

    @Test func failureIsShown() async throws {
        let window = try await makeWindow()
        mounter.setFailing()
        window.perform(.mountInFinder)
        try await waitFor { window.mountFailure != nil }
        #expect(window.mountFailure?.serverName == "photos")
        #expect(window.mountFailure?.detail?.contains("64") == true)
        #expect(window.mounts?.volumes.isEmpty == true)
    }

    @Test func sidebarActions() async throws {
        let window = try await makeWindow()
        var opened: [URL] = []
        window.mountOpener = { opened.append($0) }
        let mounts = try #require(window.mounts)
        let volume = try await mounts.mount(remote, root: VFSPath("/photos"), name: "Pics")
        window.handle(SidebarView.MountAction.reveal(volume))
        #expect(opened == [volume.mountPoint])
        window.handle(SidebarView.MountAction.unmount(volume))
        try await waitFor { mounts.volumes.isEmpty }
    }
}

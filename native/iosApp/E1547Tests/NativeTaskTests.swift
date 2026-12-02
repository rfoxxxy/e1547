import XCTest
import SwiftData
@testable import E1547

@MainActor final class NativeTaskRepositoryTests: XCTestCase {
    func testFilenamePreservesArtistOrderAndSkipsOnlyReferenceWarnings() {
        var post = taskPost(42)
        post.tags = ["artist": ["z_artist", "epilepsy_warning", "a_artist", "conditional_dnp", "sound_warning", "avoid_posting", "日本語"]]
        XCTAssertEqual(PostDownloadName.filename(for: post), "z_artist, a_artist, 日本語 - 42.png")
        post.tags = [:]; XCTAssertEqual(PostDownloadName.filename(for: post), "42.png")
    }
    func testFilenameFallsBackToPlainIDWhenArtistNameExceeds255UTF8Bytes() {
        var post = taskPost(42)
        // 246 bytes of artist + " - 42.png" (9 bytes) is exactly 255.
        post.tags = ["artist": [String(repeating: "a", count: 246)]]
        XCTAssertEqual(PostDownloadName.filename(for: post).utf8.count, 255)
        post.tags = ["artist": [String(repeating: "a", count: 247)]]
        XCTAssertEqual(PostDownloadName.filename(for: post), "42.png")
        // 90 characters but 270 UTF-8 bytes: the cap is bytes, not characters.
        post.tags = ["artist": [String(repeating: "日", count: 90)]]
        XCTAssertEqual(PostDownloadName.filename(for: post), "42.png")
    }
    func testStoredFilenameReplacesReservedAndControlCharactersInOneDirectory() throws {
        XCTAssertEqual(TaskFileStorage.safeName("a/b\\c:d*e?f\"g<h>i|j\u{0}k\u{1}l\u{1F}m\u{7F}n - 1.png"), "a_b_c_d_e_f_g_h_i_j_k_l_m\u{7F}n - 1.png")
        // A combining mark or CRLF must not hide a separator or control character inside one grapheme.
        XCTAssertEqual(TaskFileStorage.safeName("a/\u{301}b\r\nc"), "a_\u{301}b__c")
        let context = try TaskTestContext()
        var post = taskPost(1); post.tags = ["artist": ["who?/what:<is>|\"this\"*"]]
        _ = try context.repository.enqueue(posts: [post], action: .download, identity: context.owner, upvote: false)
        let task = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: true))
        let file = try context.files.destination(task: task)
        XCTAssertEqual(file.lastPathComponent, "who__what__is___this__ - 1.png")
        XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent, task.attempt?.uuidString)
        try Data([1]).write(to: file)
        XCTAssertNotNil(context.files.existing(file, identityID: context.owner.id))
    }
    func testEnqueueSkipsActionAlreadyQueuedInItsLaneAndFavoriteLaneAlternates() throws {
        let context = try TaskTestContext(), owner = context.owner
        let first = try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: owner, upvote: false)
        XCTAssertEqual(first.count, 1)
        // A second tap and a duplicate inside one batch both collapse onto the queued download.
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: owner, upvote: false), [])
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1), taskPost(2), taskPost(2)], action: .download, identity: owner, upvote: false).count, 1)
        // Download is its own lane; favorite and unfavorite share one lane per post.
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .favorite, identity: owner, upvote: true).count, 1)
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .favorite, identity: owner, upvote: true), [])
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .unfavorite, identity: owner, upvote: false).count, 1)
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .unfavorite, identity: owner, upvote: false), [])
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .favorite, identity: owner, upvote: true).count, 1)
        // Lanes are per identity.
        let other = try context.store.save(id: nil, host: "https://other.test", username: nil, secrets: IdentitySecrets())
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: other, upvote: false).count, 1)
        // Running and saving still occupy the lane; terminal rows free it.
        let running = try XCTUnwrap(context.repository.claim(identity: owner, downloads: true))
        XCTAssertEqual(running.id, first[0])
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: owner, upvote: false), [])
        let file = try context.files.destination(task: running); try Data([1]).write(to: file)
        XCTAssertTrue(try context.repository.saving(running, file: file))
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: owner, upvote: false), [])
        XCTAssertTrue(try context.repository.completed(running))
        XCTAssertEqual(try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: owner, upvote: false).count, 1)
        XCTAssertEqual(try context.repository.all(identityID: owner.id).filter { $0.postID == 1 }.map(\.action).sorted { $0.rawValue < $1.rawValue },
                       [.download, .download, .favorite, .favorite, .unfavorite])
    }
    func testRetryGoesThroughTheLaneCheck() throws {
        let context = try TaskTestContext(), owner = context.owner
        let failed = try XCTUnwrap(context.repository.enqueue(posts: [taskPost(5)], action: .download, identity: owner, upvote: false, failure: .photosDenied).first)
        let queued = try XCTUnwrap(context.repository.enqueue(posts: [taskPost(5)], action: .download, identity: owner, upvote: false).first, "A failed row does not occupy the lane")
        XCTAssertEqual(try context.repository.retry(id: failed, identityID: owner.id), queued, "Retry resolves to the already queued download")
        XCTAssertEqual(try context.repository.all(identityID: owner.id).map(\.id), [queued])
        XCTAssertEqual(try context.repository.all(identityID: owner.id).first?.status, .pending)
    }
    func testFIFOClaimsLaneAndIdentityAtomicallyAndCancelledAttemptCannotComplete() throws {
        let context = try TaskTestContext()
        let ids = try context.repository.enqueue(posts: [taskPost(1), taskPost(2)], action: .download, identity: context.owner, upvote: false)
        let mutation = try context.repository.enqueue(posts: [taskPost(3)], action: .favorite, identity: context.owner, upvote: true)
        let other = try context.store.save(id: nil, host: "https://other.test", username: nil, secrets: IdentitySecrets())
        _ = try context.repository.enqueue(posts: [taskPost(4)], action: .download, identity: other, upvote: false)
        let first = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: true))
        let second = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: true))
        XCTAssertEqual([first.id, second.id], ids)
        XCTAssertNil(try context.repository.claim(identity: context.owner, downloads: true))
        XCTAssertEqual(try context.repository.claim(identity: context.owner, downloads: false)?.id, mutation.first)
        XCTAssertTrue(try context.repository.cancel(id: first.id, identityID: context.owner.id))
        XCTAssertFalse(try context.repository.completed(first))
        XCTAssertEqual(try context.repository.current(id: first.id, identityID: context.owner.id)?.status, .cancelled)
        XCTAssertEqual(try context.repository.all(identityID: other.id).first?.status, .pending)
    }
    func testRestartDistinguishesUnsentMutationUnknownWriteAndUnknownPhotosSave() throws {
        let context = try TaskTestContext()
        _ = try context.repository.enqueue(posts: [taskPost(1), taskPost(2)], action: .favorite, identity: context.owner, upvote: true)
        _ = try context.repository.enqueue(posts: [taskPost(3)], action: .download, identity: context.owner, upvote: false)
        let unsent = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: false))
        let unknown = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: false))
        XCTAssertTrue(try context.repository.beginMutation(unknown))
        let saving = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: true))
        let file = try context.files.destination(task: saving); try Data([1, 2, 3]).write(to: file)
        XCTAssertTrue(try context.repository.saving(saving, file: file))
        XCTAssertFalse(try context.repository.cancel(id: saving.id, identityID: context.owner.id), "The OS commit is already in progress")
        try context.repository.recoverAfterRestart()
        XCTAssertFalse(try XCTUnwrap(context.repository.current(id: unsent.id, identityID: context.owner.id)).requiresReconciliation)
        XCTAssertTrue(try XCTUnwrap(context.repository.current(id: unknown.id, identityID: context.owner.id)).requiresReconciliation)
        XCTAssertEqual(try context.repository.current(id: saving.id, identityID: context.owner.id)?.error, .unknownPhotoSave)
        try context.repository.resume(identity: context.owner)
        XCTAssertEqual(try context.repository.current(id: saving.id, identityID: context.owner.id)?.status, .paused)
        XCTAssertEqual(try context.repository.current(id: unknown.id, identityID: context.owner.id)?.status, .pending)
    }
    func testRetryKeepsMetadataAndUncertaintyInOneTransactionAndClearDoneKeepsFailures() throws {
        let context = try TaskTestContext()
        _ = try context.repository.enqueue(posts: [taskPost(1)], action: .favorite, identity: context.owner, upvote: true)
        let claimed = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: false))
        XCTAssertTrue(try context.repository.beginMutation(claimed))
        try context.repository.failed(claimed, error: .unknownWrite)
        let retryID = try XCTUnwrap(context.repository.retry(id: claimed.id, identityID: context.owner.id))
        XCTAssertNotEqual(retryID, claimed.id); XCTAssertNil(try context.repository.current(id: claimed.id, identityID: context.owner.id))
        let retry = try XCTUnwrap(context.repository.current(id: retryID, identityID: context.owner.id))
        XCTAssertEqual(retry.filename, claimed.filename); XCTAssertEqual(retry.action, .favorite)
        XCTAssertTrue(retry.requiresReconciliation); XCTAssertTrue(retry.allowsReplay)
        XCTAssertTrue(try context.repository.cancel(id: retry.id, identityID: context.owner.id))
        let failedID = try context.repository.enqueue(posts: [taskPost(2)], action: .download, identity: context.owner, upvote: false, failure: .photosDenied).first
        _ = try context.repository.remove(ids: nil, identityID: context.owner.id, clearDone: true)
        XCTAssertEqual(try context.repository.all(identityID: context.owner.id).map(\.id), [try XCTUnwrap(failedID)])
    }
    func testOldTransferCleanupCannotDeleteRetryAttemptOrOtherIdentityFile() throws {
        let context = try TaskTestContext()
        _ = try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner, upvote: false)
        let first = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: true))
        let oldFile = try context.files.destination(task: first); try Data([1]).write(to: oldFile)
        _ = try context.repository.pause(identityID: context.owner.id); try context.repository.resume(identity: context.owner)
        let next = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: true))
        let newFile = try context.files.destination(task: next); try Data([2]).write(to: newFile)
        XCTAssertNotEqual(oldFile, newFile)
        context.files.remove(oldFile)
        XCTAssertEqual(try Data(contentsOf: newFile), Data([2]))
        XCTAssertNil(context.files.existing(newFile, identityID: UUID()))
        XCTAssertNotNil(context.files.existing(newFile, identityID: context.owner.id))
    }
    func testInMemoryQueueStorageNeverPrunesAnotherStoreOrProductionRoot() throws {
        let suite = "memory-task-scopes.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        let first = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: TaskVault(), defaults: defaults)
        let second = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: TaskVault(), defaults: defaults)
        defer {
            try? FileManager.default.removeItem(at: first.taskFileStorage.root)
            try? FileManager.default.removeItem(at: second.taskFileStorage.root)
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertNotEqual(first.taskFileStorage.root, TaskFileStorage().root)
        XCTAssertNotEqual(first.taskFileStorage.root, second.taskFileStorage.root)
        _ = first.tasks
        let file = first.taskFileStorage.root.appending(path: "\(UUID())/\(UUID())/\(UUID())/original.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: file)
        _ = second.tasks
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    func testSweepUsesTerminalAgeAndIsAccountScoped() throws {
        let context = try TaskTestContext(), now = Date.now
        let ids = try context.repository.enqueue(posts: [taskPost(1), taskPost(2)], action: .download, identity: context.owner, upvote: false)
        let db = ModelContext(context.store.persistence)
        let rows = try db.fetch(FetchDescriptor<NativeTaskRecord>())
        for row in rows {
            row.status = NativeTaskStatus.completed.rawValue
            row.finishedAt = now.addingTimeInterval(row.id == ids[0] ? -8 * 86400 : -2 * 86400)
        }
        let failed = NativeTaskRecord(post: taskPost(3), action: .favorite, identity: context.owner, upvote: false)
        failed.status = NativeTaskStatus.failed.rawValue; failed.finishedAt = now.addingTimeInterval(-2 * 86400); db.insert(failed)
        let other = try context.store.save(id: nil, host: "https://other.test", username: nil, secrets: IdentitySecrets())
        let foreign = NativeTaskRecord(post: taskPost(4), action: .download, identity: other, upvote: false)
        foreign.status = NativeTaskStatus.completed.rawValue; foreign.finishedAt = .distantPast; db.insert(foreign)
        try db.save(); _ = try context.repository.sweep(identityID: context.owner.id, now: now)
        XCTAssertEqual(try context.repository.all(identityID: context.owner.id).map(\.id), [ids[1]])
        XCTAssertEqual(try context.repository.all(identityID: other.id).count, 1)
    }
}

@MainActor final class NativeTaskRunnerTests: XCTestCase {
    func testBlacklistEditDuringExplicitDownloadDoesNotRevokeQueuedSave() async throws {
        let context = try TaskTestContext(), photos = TaskPhotos(), remote = TaskRemote()
        let downloader = TaskDownloader(files: context.files); downloader.suspended = true
        var post = taskPost(1); post.tags = ["general": ["cat"]]; remote.posts[1] = post
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: downloader, makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID())
        let ids = try await queue.enqueue(posts: [post], action: .download, identity: context.owner)
        try await until { downloader.running == 1 }

        try context.store.saveBlacklist("cat", for: context.owner.id)
        downloader.resumeAll(); await queue.waitForIdle()

        let completed = try XCTUnwrap(queue.repository.current(id: ids[0], identityID: context.owner.id))
        XCTAssertEqual(completed.status, .completed)
        XCTAssertEqual(photos.saved.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(queue.localOriginal(completed))), Data([1, 2, 3]))
        XCTAssertEqual(try context.store.preferences(for: context.owner.id).blacklist, "cat")
    }

    func testRepeatedSaveTapQueuesOneDownload() async throws {
        let context = try TaskTestContext(), photos = TaskPhotos(), remote = TaskRemote()
        let downloader = TaskDownloader(files: context.files); downloader.suspended = true; remote.posts[1] = taskPost(1)
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: downloader, makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID())
        let ids = try await queue.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner)
        try await until { downloader.running == 1 }
        let repeated = try await queue.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner)
        XCTAssertEqual(repeated, [])
        downloader.suspended = false; downloader.resumeAll(); await queue.waitForIdle()
        XCTAssertEqual(downloader.started, 1); XCTAssertEqual(photos.saved.count, 1)
        XCTAssertEqual(try queue.repository.all(identityID: context.owner.id).map(\.id), ids)
    }
    func testFourDownloadsAndOneMutationLaneRunIndependently() async throws {
        let context = try TaskTestContext(), photos = TaskPhotos(), remote = TaskRemote()
        let downloader = TaskDownloader(files: context.files); downloader.suspended = true
        for id in 1...7 { remote.posts[Int64(id)] = taskPost(Int64(id)) }
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: downloader, makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID())
        _ = try await queue.enqueue(posts: (1...5).map { taskPost(Int64($0)) }, action: .download, identity: context.owner)
        _ = try await queue.enqueue(posts: [taskPost(6), taskPost(7)], action: .favorite, identity: context.owner)
        try await until { downloader.running == 4 && remote.writes.count == 2 }
        XCTAssertEqual(downloader.maximum, 4); XCTAssertEqual(remote.maximumWrites, 1)
        downloader.suspended = false; downloader.resumeAll()
        await queue.waitForIdle()
        XCTAssertEqual(photos.saved.count, 5)
        XCTAssertTrue(try queue.repository.all(identityID: context.owner.id).allSatisfy { $0.status == .completed })
    }
    func testCancelledUncooperativeTransferCannotSaveToPhotosOrComplete() async throws {
        let context = try TaskTestContext(), photos = TaskPhotos(), remote = TaskRemote()
        let downloader = TaskDownloader(files: context.files); downloader.suspended = true; remote.posts[1] = taskPost(1)
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: downloader, makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID())
        let ids = try await queue.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner)
        let id = try XCTUnwrap(ids.first)
        try await until { downloader.running == 1 }
        queue.cancel(try XCTUnwrap(queue.repository.current(id: id, identityID: context.owner.id)))
        downloader.resumeAll(); await queue.waitForIdle()
        XCTAssertTrue(photos.saved.isEmpty)
        XCTAssertEqual(try queue.repository.current(id: id, identityID: context.owner.id)?.status, .cancelled)
        XCTAssertTrue(downloader.completedFiles.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }
    func testPermissionDenialAndPhotosDiskFailureStayVisibleWithoutFalseCompletion() async throws {
        let context = try TaskTestContext(), photos = TaskPhotos(), remote = TaskRemote()
        let downloader = TaskDownloader(files: context.files); remote.posts[1] = taskPost(1)
        photos.authorized = false
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: downloader, makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID())
        let ids = try await queue.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner)
        await queue.waitForIdle()
        let denied = try XCTUnwrap(queue.repository.current(id: ids[0], identityID: context.owner.id))
        XCTAssertEqual(denied.status, .failed); XCTAssertEqual(denied.error, .photosDenied); XCTAssertEqual(downloader.started, 0)
        photos.authorized = true; photos.failure = .diskFull
        await queue.retry(denied); await queue.waitForIdle()
        let failed = try XCTUnwrap(queue.repository.all(identityID: context.owner.id).first)
        XCTAssertEqual(failed.status, .failed); XCTAssertEqual(failed.error, .diskFull)
        XCTAssertNotNil(queue.localOriginal(failed), "Keep the original for export/retry after Photos rejects it")
        queue.clearDone(identityID: context.owner.id)
        XCTAssertEqual(try queue.repository.all(identityID: context.owner.id).count, 1)
    }
    func testRestartUnknownFavoriteReconcilesBeforeExplicitReplayAndDoesNotRepeatVote() async throws {
        let context = try TaskTestContext(), remote = TaskRemote(), photos = TaskPhotos()
        remote.posts[1] = taskPost(1)
        _ = try context.repository.enqueue(posts: [taskPost(1)], action: .favorite, identity: context.owner, upvote: true)
        let interrupted = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: false))
        XCTAssertTrue(try context.repository.beginMutation(interrupted))
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID()); await queue.waitForIdle()
        let paused = try XCTUnwrap(queue.repository.all(identityID: context.owner.id).first)
        XCTAssertEqual(paused.status, .paused); XCTAssertEqual(paused.error, .unknownWrite); XCTAssertTrue(remote.writes.isEmpty)
        await queue.retry(paused); await queue.waitForIdle()
        XCTAssertEqual(remote.writes, [1]); XCTAssertTrue(remote.votes.isEmpty)
        XCTAssertEqual(try queue.repository.all(identityID: context.owner.id).first?.status, .completed)
    }
    func testRestoredUnknownPhotosSaveStaysPausedUntilFreshMetadataAndExplicitRetry() async throws {
        let context = try TaskTestContext(), remote = TaskRemote(), photos = TaskPhotos()
        remote.posts[1] = taskPost(1)
        _ = try context.repository.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner, upvote: false)
        let accepted = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: true))
        let original = try context.files.destination(task: accepted); try Data([1, 2, 3]).write(to: original)
        XCTAssertTrue(try context.repository.saving(accepted, file: original))
        let backup = try NativeBackupService.snapshot(store: context.store)
        try context.store.replaceLocalData(with: NativeBackup.decode(backup.encoded()))
        let owner = try XCTUnwrap(context.store.active)
        try context.store.updateSecrets(IdentitySecrets(apiKey: "test-key"), for: owner.id)
        let downloader = TaskDownloader(files: context.files)
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: downloader, makeRemote: { _, _ in remote })
        queue.activate(identity: owner, generation: UUID()); await queue.waitForIdle()
        let paused = try XCTUnwrap(queue.repository.all(identityID: owner.id).first)
        XCTAssertEqual(paused.status, .paused); XCTAssertEqual(paused.error, .unknownPhotoSave)
        XCTAssertNil(paused.fileURL); XCTAssertNil(paused.localFile)
        XCTAssertEqual(remote.reads, 0); XCTAssertTrue(photos.saved.isEmpty)
        await queue.retry(paused); await queue.waitForIdle()
        XCTAssertGreaterThanOrEqual(remote.reads, 2, "Explicit retry refreshes metadata before claiming and rechecks the current post")
        XCTAssertEqual(downloader.started, 1); XCTAssertEqual(photos.saved.count, 1)
        XCTAssertEqual(try queue.repository.all(identityID: owner.id).first?.status, .completed)
    }
    func testRestoredUnknownFavoriteReadsBeforeExplicitReplayAndNeverRepeatsVote() async throws {
        let context = try TaskTestContext(), remote = TaskRemote()
        remote.posts[1] = taskPost(1)
        _ = try context.repository.enqueue(posts: [taskPost(1)], action: .favorite, identity: context.owner, upvote: true)
        let started = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: false))
        XCTAssertTrue(try context.repository.beginMutation(started))
        let backup = try NativeBackupService.snapshot(store: context.store)
        try context.store.replaceLocalData(with: NativeBackup.decode(backup.encoded()))
        let owner = try XCTUnwrap(context.store.active)
        try context.store.updateSecrets(IdentitySecrets(apiKey: "test-key"), for: owner.id)
        let queue = NativeTaskQueue(store: context.store, photos: TaskPhotos(), files: context.files, makeRemote: { _, _ in remote })
        queue.activate(identity: owner, generation: UUID()); await queue.waitForIdle()
        let paused = try XCTUnwrap(queue.repository.all(identityID: owner.id).first)
        XCTAssertEqual(paused.error, .restored); XCTAssertTrue(paused.requiresReconciliation)
        XCTAssertTrue(remote.writes.isEmpty); XCTAssertEqual(remote.reads, 0)
        await queue.retry(paused); await queue.waitForIdle()
        XCTAssertEqual(remote.writes, [1]); XCTAssertEqual(remote.readCountsAtWrite, [1])
        XCTAssertTrue(remote.votes.isEmpty)
        XCTAssertEqual(try queue.repository.all(identityID: owner.id).first?.status, .completed)
    }
    func testUnknownFavoriteStateNeverCompletesOrReplaysAndRevokesOldRetryPermission() async throws {
        for action in [NativeTaskAction.favorite, .unfavorite] {
            let context = try TaskTestContext(), remote = TaskRemote()
            var unknown = taskPost(1); unknown.favoriteStateKnown = false; unknown.favorited = false
            remote.posts[1] = unknown
            _ = try context.repository.enqueue(posts: [taskPost(1)], action: action, identity: context.owner, upvote: true)
            let interrupted = try XCTUnwrap(context.repository.claim(identity: context.owner, downloads: false))
            XCTAssertTrue(try context.repository.beginMutation(interrupted))
            let queue = NativeTaskQueue(store: context.store, photos: TaskPhotos(), files: context.files, makeRemote: { _, _ in remote })
            queue.activate(identity: context.owner, generation: UUID()); await queue.waitForIdle()
            var paused = try XCTUnwrap(queue.repository.all(identityID: context.owner.id).first)
            XCTAssertEqual(paused.status, .paused); XCTAssertEqual(paused.error, .unknownWrite)
            XCTAssertTrue(remote.writes.isEmpty)
            await queue.retry(paused); await queue.waitForIdle()
            paused = try XCTUnwrap(queue.repository.all(identityID: context.owner.id).first)
            XCTAssertEqual(paused.status, .paused); XCTAssertFalse(paused.allowsReplay)
            XCTAssertTrue(remote.writes.isEmpty); XCTAssertTrue(remote.votes.isEmpty)
            var known = unknown; known.favoriteStateKnown = true; known.favorited = action == .unfavorite
            remote.posts[1] = known
            queue.activate(identity: context.owner, generation: UUID()); await queue.waitForIdle()
            paused = try XCTUnwrap(queue.repository.all(identityID: context.owner.id).first)
            XCTAssertEqual(paused.status, .paused); XCTAssertTrue(remote.writes.isEmpty, "An old Retry cannot authorize replay after a later known read")
            await queue.retry(paused); await queue.waitForIdle()
            XCTAssertEqual(remote.writes, [1]); XCTAssertTrue(remote.votes.isEmpty)
            XCTAssertEqual(try queue.repository.all(identityID: context.owner.id).first?.status, .completed)
        }
    }
    func testUnknownReadbackAfterFailedFavoriteResponseCannotProveAcceptance() async throws {
        for action in [NativeTaskAction.favorite, .unfavorite] {
            let context = try TaskTestContext(), remote = TaskRemote()
            var post = taskPost(1); post.favorited = action == .unfavorite
            remote.posts[1] = post; remote.failAfterWrite = true; remote.unknownAfterWrite = true
            let queue = NativeTaskQueue(store: context.store, photos: TaskPhotos(), files: context.files, makeRemote: { _, _ in remote })
            queue.activate(identity: context.owner, generation: UUID())
            _ = try await queue.enqueue(posts: [post], action: action, identity: context.owner, upvote: true)
            await queue.waitForIdle()
            let paused = try XCTUnwrap(queue.repository.all(identityID: context.owner.id).first)
            XCTAssertEqual(remote.writes, [1]); XCTAssertEqual(paused.status, .paused)
            XCTAssertEqual(paused.error, .unknownWrite); XCTAssertFalse(paused.allowsReplay)
            XCTAssertTrue(remote.votes.isEmpty)
            await queue.retry(paused); await queue.waitForIdle()
            XCTAssertEqual(remote.writes, [1], "Unknown matching fallback must neither complete nor send another write")
            XCTAssertEqual(try queue.repository.all(identityID: context.owner.id).first?.status, .paused)
        }
    }
    func testAcceptedFavoriteSurvivesOptionalVoteFailureAndUnknownResponseIsReadBack() async throws {
        let context = try TaskTestContext(), remote = TaskRemote()
        remote.posts[1] = taskPost(1); remote.voteFails = true; remote.failAfterWrite = true
        let queue = NativeTaskQueue(store: context.store, photos: TaskPhotos(), files: context.files, makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID())
        _ = try await queue.enqueue(posts: [taskPost(1)], action: .favorite, identity: context.owner, upvote: true)
        await queue.waitForIdle()
        XCTAssertEqual(try queue.repository.all(identityID: context.owner.id).first?.status, .completed)
        XCTAssertEqual(remote.posts[1]?.favorited, true)
        XCTAssertEqual(remote.votes.map(\.noUnvote), [true]); XCTAssertEqual(remote.votes.map(\.score), [1])
        XCTAssertGreaterThanOrEqual(remote.reads, 2)
    }
    func testAccountSwitchStopsOldTransfersAndNeverUsesNewCredentialsForThem() async throws {
        let context = try TaskTestContext(), remote = TaskRemote(), photos = TaskPhotos()
        let downloader = TaskDownloader(files: context.files); downloader.suspended = true; remote.posts[1] = taskPost(1)
        var owners: [Identity] = []
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: downloader, makeRemote: { identity, _ in owners.append(identity); return remote })
        queue.activate(identity: context.owner, generation: UUID())
        _ = try await queue.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner)
        try await until { downloader.running == 1 }
        let other = try context.store.save(id: nil, host: "https://other.test", username: "other", secrets: IdentitySecrets(apiKey: "other-key"))
        queue.activate(identity: other, generation: UUID()); downloader.resumeAll(); await queue.waitForIdle()
        XCTAssertTrue(photos.saved.isEmpty); XCTAssertEqual(owners, [context.owner])
        XCTAssertEqual(try queue.repository.all(identityID: context.owner.id).first?.status, .paused)
        XCTAssertTrue(try queue.repository.all(identityID: other.id).isEmpty)
    }
    func testPhotosCommitIsVisibleAndCannotBeCancelledAfterOSAcceptedIt() async throws {
        let context = try TaskTestContext(), photos = TaskPhotos(), remote = TaskRemote()
        remote.posts[1] = taskPost(1); photos.suspended = true
        let queue = NativeTaskQueue(store: context.store, photos: photos, files: context.files, downloader: TaskDownloader(files: context.files), makeRemote: { _, _ in remote })
        queue.activate(identity: context.owner, generation: UUID())
        let ids = try await queue.enqueue(posts: [taskPost(1)], action: .download, identity: context.owner)
        try await until { photos.continuation != nil }
        let saving = try XCTUnwrap(queue.repository.current(id: ids[0], identityID: context.owner.id))
        XCTAssertEqual(saving.status, .saving); XCTAssertFalse(saving.status.cancellable)
        XCTAssertTrue(queue.hasUncancellableSave)
        do { try await queue.prepareForDataReplacement(); XCTFail("Restore must wait for an accepted PhotoKit commit") }
        catch { XCTAssertEqual(error as? BackupError, .photosSaving) }
        queue.cancel(saving)
        XCTAssertEqual(try queue.repository.current(id: saving.id, identityID: context.owner.id)?.status, .saving)
        photos.continuation?.resume(); photos.continuation = nil
        await queue.waitForIdle()
        XCTAssertEqual(try queue.repository.current(id: saving.id, identityID: context.owner.id)?.status, .completed)
        XCTAssertEqual(photos.saved.count, 1)
    }
    private func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition())
    }
}

@MainActor final class NativeTaskMigrationTests: XCTestCase {
    func testV6MigrationKeepsPendingNotificationAndAddsAnEmptyQueue() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("v6.store"), owner = Identity(id: UUID(), host: "https://e926.net", username: nil)
        try createV6(url: url, owner: owner)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>()).first?.delta, 1)
        XCTAssertTrue(try context.fetch(FetchDescriptor<NativeTaskRecord>()).isEmpty)
        context.insert(NativeTaskRecord(post: taskPost(42), action: .favorite, identity: owner, upvote: false)); try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<NativeTaskRecord>()).count, 1)
    }
    private func createV6(url: URL, owner: Identity) throws {
        let schema = Schema(versionedSchema: NativeSchemaV6.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        context.insert(IdentityRecord(id: owner.id, host: owner.host, username: nil))
        let before = SavedExpression(id: UUID(), identityID: owner.id, expression: "cat", title: nil, alias: nil, kind: .notify, latestPostID: 100, unseenCount: 0, thumbnail: nil, updatedAt: nil)
        let after = SavedExpression(id: before.id, identityID: owner.id, expression: "cat", title: nil, alias: nil, kind: .notify, latestPostID: 101, unseenCount: 1, thumbnail: nil, updatedAt: .now)
        context.insert(try FollowNotificationOutboxRecord(event: FollowSyncEvent(before: before, after: after, thumbnailPost: nil), owner: owner))
        try context.save()
    }
}

@MainActor private final class TaskTestContext {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("task-tests-" + UUID().uuidString)
    let suite = "task.tests.\(UUID())"
    let files: TaskFileStorage
    let store: IdentityStore
    let owner: Identity
    let repository: NativeTaskRepository
    init() throws {
        files = TaskFileStorage(root: root.appending(path: "originals"))
        store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: TaskVault(), defaults: UserDefaults(suiteName: suite)!, taskFiles: files)
        owner = try store.save(id: nil, host: "https://fixture.test", username: "reader", secrets: IdentitySecrets(apiKey: "test-key"))
        store.activate(owner.id); repository = NativeTaskRepository(store: store)
    }
    deinit { try? FileManager.default.removeItem(at: root); UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
}
@MainActor private final class TaskVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ value: IdentitySecrets, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}
private func taskPost(_ id: Int64) -> Post {
    var value = Post(id: id, previewURL: nil, fileURL: URL(string: "https://fixture.test/\(id).png"), mediaVariants: [])
    value.fileExtension = "png"; return value
}
@MainActor private final class TaskPhotos: PhotoLibraryWriting {
    var authorized = true
    var saved: [URL] = []
    var failure: NativeTaskError?
    var suspended = false
    var continuation: CheckedContinuation<Void, Never>?
    func requestAuthorization() async -> Bool { authorized }
    func save(file: URL, filename: String, fileExtension: String) async throws {
        if let failure { throw failure }
        if suspended { await withCheckedContinuation { continuation = $0 } }
        saved.append(file)
    }
}
@MainActor private final class TaskRemote: NativeTaskRemote {
    struct Vote { let id: Int64; let score: Int; let noUnvote: Bool }
    var posts: [Int64: Post] = [:]
    var writes: [Int64] = []
    var readCountsAtWrite: [Int] = []
    var votes: [Vote] = []
    var reads = 0
    var activeWrites = 0
    var maximumWrites = 0
    var voteFails = false
    var failAfterWrite = false
    var unknownAfterWrite = false
    func post(id: Int64) async throws -> Post { reads += 1; return try XCTUnwrap(posts[id]) }
    func setFavorite(id: Int64, favorite: Bool) async throws {
        readCountsAtWrite.append(reads)
        activeWrites += 1; maximumWrites = max(maximumWrites, activeWrites); defer { activeWrites -= 1 }
        try await Task.sleep(for: .milliseconds(10))
        writes.append(id); posts[id]?.favorited = favorite
        if unknownAfterWrite { posts[id]?.favoriteStateKnown = false }
        if failAfterWrite { throw NativeAPIError.transport }
    }
    func vote(id: Int64, score: Int, noUnvote: Bool) async throws {
        votes.append(Vote(id: id, score: score, noUnvote: noUnvote)); if voteFails { throw NativeAPIError.validation }
    }
    func close() {}
}
@MainActor private final class TaskDownloader: QueuedOriginalDownloading {
    let files: TaskFileStorage
    var suspended = false
    var started = 0
    var running = 0
    var maximum = 0
    var completedFiles: [URL] = []
    var continuations: [CheckedContinuation<Void, Never>] = []
    init(files: TaskFileStorage) { self.files = files }
    func download(post: Post, task: NativeQueuedTask, context: MediaRequestContext, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        started += 1; running += 1; maximum = max(maximum, running); defer { running -= 1 }
        progress(0.5)
        if suspended { await withCheckedContinuation { continuations.append($0) } }
        let destination = try files.destination(task: task); try Data([1, 2, 3]).write(to: destination)
        completedFiles.append(destination); progress(1); return destination
    }
    func resumeAll() { let values = continuations; continuations = []; for value in values { value.resume() } }
}

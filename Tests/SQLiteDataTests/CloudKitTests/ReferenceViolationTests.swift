#if canImport(CloudKit)
  import CloudKit
  import ConcurrencyExtras
  import CustomDump
  import InlineSnapshotTesting
  import SQLiteData
  import SQLiteDataTestSupport
  import SnapshotTestingCustomDump
  import Testing
  import TestLocals

  extension BaseCloudKitTests {
    @MainActor
    final class ReferenceViolationTests: BaseCloudKitTests, @unchecked Sendable {
      // * Local client moves a reminder to a list.
      // * At same time, remote deletes that list.
      // => When data is synchronized the reminder and list are deleted.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func moveReminderToList_RemoteDeletesList() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
            RemindersList(id: 2, title: "Business")
            Reminder(id: 1, title: "Get milk", remindersListID: 1)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        let modifications = try syncEngine.modifyRecords(
          scope: .private,
          deleting: [RemindersList.recordID(for: 2)]
        )
        try withDependencies {
          $0.currentTime.now += 1
        } operation: {
          try userDatabase.userWrite { db in
            try Reminder.find(1).update { $0.remindersListID = 2 }.execute(db)
          }
        }

        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        await modifications.notify()
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        try await userDatabase.read { db in
          try #expect(Reminder.find(1).fetchCount(db) == 0)
          try #expect(RemindersList.find(2).fetchCount(db) == 0)
        }
        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }

        try await userDatabase.read { db in
          try #expect(Reminder.count().fetchOne(db) == 0)
          try #expect(
            RemindersList.all.fetchAll(db) == [
              RemindersList(id: 1, title: "Personal")
            ]
          )
        }
      }

      // * Local client deletes a list
      // * At the same time, remote adds a reminder to that list.
      // * Local data is sync'd first, then remote data syncs.
      // => Deletion is rejected and the list and reminder are sync'd to local client.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func deleteList_RemoteAddsReminderToList() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        try await withDependencies {
          $0.currentTime.now += 1
        } operation: {
          try await userDatabase.userWrite { db in
            try RemindersList.find(1).delete().execute(db)
          }
        }
        let modifications = try withDependencies {
          $0.currentTime.now += 2
        } operation: {
          let reminderRecord = CKRecord(
            recordType: Reminder.tableName,
            recordID: Reminder.recordID(for: 1)
          )
          reminderRecord.setValue(1, forKey: "id", at: now)
          reminderRecord.setValue("Get milk", forKey: "title", at: now)
          reminderRecord.setValue(1, forKey: "remindersListID", at: now)
          reminderRecord.parent = CKRecord.Reference(
            recordID: RemindersList.recordID(for: 1),
            action: .none
          )
          return try syncEngine.modifyRecords(scope: .private, saving: [reminderRecord])
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        await modifications.notify()

        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 1,
                  remindersListID: 1,
                  title: "Get milk"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }

        try await userDatabase.read { db in
          try #expect(
            Reminder.all.fetchAll(db) == [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
          )
          try #expect(
            RemindersList.all.fetchAll(db) == [RemindersList(id: 1, title: "Personal")]
          )
        }
      }

      // * Local client deletes a list
      // * At the same time, remote adds a reminder to that list.
      // * Remote data is sync'd first, then local data syncs.
      // => Deletion is rejected and the list and reminder are sync'd to local client.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func deleteList_RemoteAddsReminderToList_Variation() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        try await withDependencies {
          $0.currentTime.now += 1
        } operation: {
          try await userDatabase.userWrite { db in
            try RemindersList.find(1).delete().execute(db)
          }
        }
        let modifications = try withDependencies {
          $0.currentTime.now += 2
        } operation: {
          let reminderRecord = CKRecord(
            recordType: Reminder.tableName,
            recordID: Reminder.recordID(for: 1)
          )
          reminderRecord.setValue(1, forKey: "id", at: now)
          reminderRecord.setValue("Get milk", forKey: "title", at: now)
          reminderRecord.setValue(1, forKey: "remindersListID", at: now)
          reminderRecord.parent = CKRecord.Reference(
            recordID: RemindersList.recordID(for: 1),
            action: .none
          )
          return try syncEngine.modifyRecords(scope: .private, saving: [reminderRecord])
        }
        await modifications.notify()
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 1,
                  remindersListID: 1,
                  title: "Get milk"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }

        try await userDatabase.read { db in
          try #expect(
            Reminder.all.fetchAll(db) == [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
          )
          try #expect(
            RemindersList.all.fetchAll(db) == [RemindersList(id: 1, title: "Personal")]
          )
        }
      }

      // * Local client move child to parent.
      // * Remote client deletes parent.
      // * Local data is sync'd first, then remote data syncs.
      // => Local client sets parent relationship to NULL and parent is deleted.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func moveChildToParent_RemoteDeletesParent_CascadeSetNull() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            Parent(id: 1)
            Parent(id: 2)
            ChildWithOnDeleteSetNull(id: 1, parentID: 1)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        let modifications = try syncEngine.modifyRecords(
          scope: .private,
          deleting: [Parent.recordID(for: 2)]
        )
        try await withDependencies {
          $0.currentTime.now += 1
        } operation: {
          try await userDatabase.userWrite { db in
            try ChildWithOnDeleteSetNull.find(1).update { $0.parentID = #bind(2) }.execute(db)
          }
        }
        try await withDependencies {
          $0.currentTime.now += 2
        } operation: {
          try await syncEngine.processPendingRecordZoneChanges(scope: .private)
          await modifications.notify()
          try await syncEngine.processPendingRecordZoneChanges(scope: .private)

          assertInlineSnapshot(of: container, as: .customDump) {
            """
            MockCloudContainer(
              privateCloudDatabase: MockCloudDatabase(
                databaseScope: .private,
                storage: [
                  [0]: CKRecord(
                    recordID: CKRecord.ID(1:childWithOnDeleteSetNulls/zone/__defaultOwner__),
                    recordType: "childWithOnDeleteSetNulls",
                    parent: nil,
                    share: nil,
                    id: 1
                  ),
                  [1]: CKRecord(
                    recordID: CKRecord.ID(1:parents/zone/__defaultOwner__),
                    recordType: "parents",
                    parent: nil,
                    share: nil,
                    id: 1
                  )
                ]
              ),
              sharedCloudDatabase: MockCloudDatabase(
                databaseScope: .shared,
                storage: []
              )
            )
            """
          }
          assertQuery(ChildWithOnDeleteSetNull.all, database: userDatabase.database) {
            """
            ┌───────────────────────────┐
            │ ChildWithOnDeleteSetNull( │
            │   id: 1,                  │
            │   parentID: nil           │
            │ )                         │
            └───────────────────────────┘
            """
          }
          assertQuery(Parent.all, database: userDatabase.database) {
            """
            ┌───────────────┐
            │ Parent(id: 1) │
            └───────────────┘
            """
          }
        }
      }

      // * Local client move child to parent.
      // * Remote client deletes parent.
      // * Local data is sync'd first, then remote data syncs.
      // => Local client sets parent relationship to default value.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func moveChildToParent_RemoteDeletesParent_CascadeSetDefault() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            Parent(id: 0)
            Parent(id: 1)
            Parent(id: 2)
            ChildWithOnDeleteSetDefault(id: 1, parentID: 1)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        let modifications = try syncEngine.modifyRecords(
          scope: .private,
          deleting: [Parent.recordID(for: 2)]
        )
        try await withDependencies {
          $0.currentTime.now += 1
        } operation: {
          try await userDatabase.userWrite { db in
            try ChildWithOnDeleteSetDefault.find(1).update { $0.parentID = 2 }.execute(db)
          }
        }
        try await withDependencies {
          $0.currentTime.now += 2
        } operation: {
          try await syncEngine.processPendingRecordZoneChanges(scope: .private)
          await modifications.notify()
          try await syncEngine.processPendingRecordZoneChanges(scope: .private)

          assertInlineSnapshot(of: container, as: .customDump) {
            """
            MockCloudContainer(
              privateCloudDatabase: MockCloudDatabase(
                databaseScope: .private,
                storage: [
                  [0]: CKRecord(
                    recordID: CKRecord.ID(1:childWithOnDeleteSetDefaults/zone/__defaultOwner__),
                    recordType: "childWithOnDeleteSetDefaults",
                    parent: CKReference(recordID: CKRecord.ID(0:parents/zone/__defaultOwner__)),
                    share: nil,
                    id: 1,
                    parentID: 0
                  ),
                  [1]: CKRecord(
                    recordID: CKRecord.ID(0:parents/zone/__defaultOwner__),
                    recordType: "parents",
                    parent: nil,
                    share: nil,
                    id: 0
                  ),
                  [2]: CKRecord(
                    recordID: CKRecord.ID(1:parents/zone/__defaultOwner__),
                    recordType: "parents",
                    parent: nil,
                    share: nil,
                    id: 1
                  )
                ]
              ),
              sharedCloudDatabase: MockCloudDatabase(
                databaseScope: .shared,
                storage: []
              )
            )
            """
          }
          try await userDatabase.read { db in
            try #expect(
              ChildWithOnDeleteSetDefault.all.fetchAll(db) == [
                ChildWithOnDeleteSetDefault(id: 1, parentID: 0)
              ]
            )
            try #expect(
              Parent.all.fetchAll(db) == [Parent(id: 0), Parent(id: 1)]
            )
          }
        }
      }

      // * The server rejects lists, e.g. their record type was not deployed to Production.
      // * Local client creates a list and a reminder in it. In the same batch the list fails with
      //   'invalidArguments' and the reminder with 'referenceViolation'.
      // => The reminder is kept and waits locally until the next send operation.
      // * The server accepts lists again and the user adds another reminder.
      // => The list and both reminders are uploaded.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func addListAndReminder_ServerRejectsList() async throws {
        syncEngine.private.database.state.withValue {
          $0.rejectedRecordTypes = [RemindersList.tableName: .invalidArguments]
        }
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
            Reminder(id: 1, title: "Get milk", remindersListID: 1)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        try await userDatabase.read { db in
          try #expect(
            Reminder.all.fetchAll(db) == [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
          )
        }
        #expect(syncEngine.private.state.pendingRecordZoneChanges.isEmpty)
        #expect(
          syncEngine.private.database.state.withValue {
            $0.storage.values.allSatisfy(\.records.isEmpty)
          }
        )

        syncEngine.private.database.state.withValue { $0.rejectedRecordTypes = [:] }
        try await userDatabase.userWrite { db in
          try Reminder.insert { Reminder(id: 2, title: "Get bread", remindersListID: 1) }
            .execute(db)
        }
        // NB: A new send operation releases the records waiting in the local queue.
        try await syncEngine.sendChanges()

        try await userDatabase.read { db in
          try #expect(
            Reminder.order(by: \.id).fetchAll(db) == [
              Reminder(id: 1, title: "Get milk", remindersListID: 1),
              Reminder(id: 2, title: "Get bread", remindersListID: 1),
            ]
          )
        }
        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 1,
                  isCompleted: 0,
                  remindersListID: 1,
                  title: "Get milk"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(2:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 2,
                  isCompleted: 0,
                  remindersListID: 1,
                  title: "Get bread"
                ),
                [2]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }
      }

      // * The server rejects lists, e.g. their record type was not deployed to Production.
      // * Local client creates a list. Its save fails and is not retried.
      // * Later, local client adds a reminder to the list. It is sent alone and fails with
      //   'referenceViolation'.
      // => The reminder is kept, and it is sent once more together with the list.
      // => That fails again, and both wait locally until the next send operation.
      // * The server accepts lists again and the user adds another reminder.
      // => The list and both reminders are uploaded.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func addReminderToListRejectedByServer() async throws {
        syncEngine.private.database.state.withValue {
          $0.rejectedRecordTypes = [RemindersList.tableName: .invalidArguments]
        }
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        #expect(syncEngine.private.state.pendingRecordZoneChanges.isEmpty)

        try await userDatabase.userWrite { db in
          try Reminder.insert { Reminder(id: 1, title: "Get milk", remindersListID: 1) }
            .execute(db)
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        #expect(
          syncEngine.private.state.pendingRecordZoneChanges == [
            .saveRecord(RemindersList.recordID(for: 1)),
            .saveRecord(Reminder.recordID(for: 1)),
          ]
        )

        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        #expect(syncEngine.private.state.pendingRecordZoneChanges.isEmpty)
        #expect(
          syncEngine.private.database.state.withValue {
            $0.storage.values.allSatisfy(\.records.isEmpty)
          }
        )
        try await userDatabase.read { db in
          try #expect(
            Reminder.all.fetchAll(db) == [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
          )
        }

        syncEngine.private.database.state.withValue { $0.rejectedRecordTypes = [:] }
        try await userDatabase.userWrite { db in
          try Reminder.insert { Reminder(id: 2, title: "Get bread", remindersListID: 1) }
            .execute(db)
        }
        // NB: A new send operation releases the records waiting in the local queue.
        try await syncEngine.sendChanges()

        try await userDatabase.read { db in
          try #expect(
            Reminder.order(by: \.id).fetchAll(db) == [
              Reminder(id: 1, title: "Get milk", remindersListID: 1),
              Reminder(id: 2, title: "Get bread", remindersListID: 1),
            ]
          )
        }
        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 1,
                  isCompleted: 0,
                  remindersListID: 1,
                  title: "Get milk"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(2:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 2,
                  isCompleted: 0,
                  remindersListID: 1,
                  title: "Get bread"
                ),
                [2]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }
      }

      // * Local client creates a list. Its save fails and is not retried (e.g. it was lost).
      // * Local client adds a reminder to the list. It is sent alone and fails with
      //   'referenceViolation'.
      // => The reminder is kept, and the list and reminder are uploaded on the next send.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func addReminderToListThatWasNeverUploaded() async throws {
        syncEngine.private.database.state.withValue {
          $0.rejectedRecordTypes = [RemindersList.tableName: .invalidArguments]
        }
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        syncEngine.private.database.state.withValue { $0.rejectedRecordTypes = [:] }

        try await userDatabase.userWrite { db in
          try Reminder.insert { Reminder(id: 1, title: "Get milk", remindersListID: 1) }
            .execute(db)
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        #expect(syncEngine.private.state.pendingRecordZoneChanges.isEmpty)
        try await userDatabase.read { db in
          try #expect(
            Reminder.all.fetchAll(db) == [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
          )
        }
        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 1,
                  isCompleted: 0,
                  remindersListID: 1,
                  title: "Get milk"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }
      }

      // * The server rejects lists, e.g. their record type was not deployed to Production.
      // * Local client creates a list and a reminder in it, and the sync engine keeps asking for
      //   batches within one send operation, like CKSyncEngine does.
      // => The list and reminder are sent once, then the send operation ends.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func addListAndReminder_ServerRejectsList_NoResendWithinOneSend() async throws {
        syncEngine.private.database.state.withValue {
          $0.rejectedRecordTypes = [RemindersList.tableName: .invalidArguments]
        }
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
            Reminder(id: 1, title: "Get milk", remindersListID: 1)
          }
        }

        syncEngine.private.state.hasPendingUntrackedChanges = true
        var batchCount = 0
        while syncEngine.private.state.hasPendingUntrackedChanges, batchCount < 10 {
          try await syncEngine.processPendingRecordZoneChanges(scope: .private)
          batchCount += 1
        }
        #expect(batchCount == 2)
        #expect(syncEngine.private.state.pendingRecordZoneChanges.isEmpty)
        try await userDatabase.read { db in
          try #expect(
            Reminder.all.fetchAll(db) == [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
          )
        }

        // NB: The next send operation sends them again.
        syncEngine.private.database.state.withValue { $0.rejectedRecordTypes = [:] }
        try await syncEngine.sendChanges()
        #expect(
          syncEngine.private.database.state.withValue {
            $0.storage.values.reduce(0) { $0 + $1.records.count }
          } == 2
        )
      }

      // * The server rejects lists. Local client creates a list; its save is not retried.
      // * Local client adds a reminder to the list and sends it.
      // * Before the 'referenceViolation' result arrives, the user deletes the reminder.
      // => The reminder's pending delete is kept, and no save of it is queued.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func deleteReminderBeforeReferenceViolationArrives() async throws {
        syncEngine.private.database.state.withValue {
          $0.rejectedRecordTypes = [RemindersList.tableName: .invalidArguments]
        }
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        try await userDatabase.userWrite { db in
          try Reminder.insert { Reminder(id: 1, title: "Get milk", remindersListID: 1) }
            .execute(db)
        }
        let sentChanges = try await syncEngine.sendPendingRecordZoneChanges(scope: .private)
        try await userDatabase.userWrite { db in
          try Reminder.find(1).delete().execute(db)
        }
        await sentChanges.receive()

        #expect(
          !syncEngine.private.state.pendingRecordZoneChanges.contains(
            .saveRecord(Reminder.recordID(for: 1))
          )
        )
        let locallyPendingChanges = try await syncEngine.metadatabase.read { db in
          try PendingRecordZoneChange.select(\.pendingRecordZoneChange).fetchAll(db)
        }
        #expect(!locallyPendingChanges.contains(.saveRecord(Reminder.recordID(for: 1))))

        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        #expect(syncEngine.private.state.pendingRecordZoneChanges.isEmpty)
      }

      // * Local client creates a list and a reminder in it; both are uploaded.
      // * Local client creates a second list, which the server rejects, and moves the reminder
      //   to it. The reminder fails with 'referenceViolation', and both wait in the local queue.
      // * The user deletes the reminder, then the server accepts the second list.
      // => The reminder's delete is sent; its old save does not replace it.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func deleteDeferredReminder() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
            Reminder(id: 1, title: "Get milk", remindersListID: 1)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        syncEngine.private.database.state.withValue {
          $0.rejectedRecordIDs = [RemindersList.recordID(for: 2): .invalidArguments]
        }
        try await withDependencies {
          $0.currentTime.now += 1
        } operation: {
          try await userDatabase.userWrite { db in
            try RemindersList.insert { RemindersList(id: 2, title: "Business") }.execute(db)
            try Reminder.find(1).update { $0.remindersListID = 2 }.execute(db)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        try await userDatabase.read { db in
          try #expect(Reminder.find(1).fetchCount(db) == 1)
        }

        try await withDependencies {
          $0.currentTime.now += 2
        } operation: {
          try await userDatabase.userWrite { db in
            try Reminder.find(1).delete().execute(db)
          }
        }
        syncEngine.private.database.state.withValue { $0.rejectedRecordIDs = [:] }
        try await syncEngine.sendChanges()

        #expect(syncEngine.private.state.pendingRecordZoneChanges.isEmpty)
        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(2:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 2,
                  title: "Business"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }
      }

      // * Local client creates a list and a reminder in it. The list is saved, but the reminder
      //   fails with 'referenceViolation' in the same batch.
      // => The reminder is kept and sent again.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func referenceViolationWhenParentSavedInSameBatch() async throws {
        syncEngine.private.database.state.withValue {
          $0.rejectedRecordIDs = [Reminder.recordID(for: 1): .referenceViolation]
        }
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
            Reminder(id: 1, title: "Get milk", remindersListID: 1)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        #expect(
          syncEngine.private.state.pendingRecordZoneChanges == [
            .saveRecord(Reminder.recordID(for: 1))
          ]
        )

        syncEngine.private.database.state.withValue { $0.rejectedRecordIDs = [:] }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        try await userDatabase.read { db in
          try #expect(
            Reminder.all.fetchAll(db) == [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
          )
        }
        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 1,
                  isCompleted: 0,
                  remindersListID: 1,
                  title: "Get milk"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }
      }

      // * Local client creates two lists and a reminder; all are uploaded.
      // * The second list's last known server record is cleared (as 'clearServerRecord' does).
      // * Remote deletes the second list while local client moves the reminder to it.
      // => A missing last known server record does not count as "never uploaded": the reminder
      //    is deleted, as before.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test func moveReminderToList_RemoteDeletesList_ClearedServerRecord() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
            RemindersList(id: 2, title: "Business")
            Reminder(id: 1, title: "Get milk", remindersListID: 1)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        try await userDatabase.write { db in
          try SyncMetadata
            .find(RemindersList.recordID(for: 2))
            .update {
              $0.lastKnownServerRecord = #bind(nil)
              $0._lastKnownServerRecordAllFields = #bind(nil)
            }
            .execute(db)
        }

        let modifications = try syncEngine.modifyRecords(
          scope: .private,
          deleting: [RemindersList.recordID(for: 2)]
        )
        try withDependencies {
          $0.currentTime.now += 1
        } operation: {
          try userDatabase.userWrite { db in
            try Reminder.find(1).update { $0.remindersListID = 2 }.execute(db)
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
        try await userDatabase.read { db in
          try #expect(Reminder.find(1).fetchCount(db) == 0)
        }
        await modifications.notify()
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)
      }

      // * The user's iCloud storage is full.
      // * Local client creates a list and a reminder in it. Both saves fail with
      //   'quotaExceeded' and wait until a later save succeeds.
      // * The user frees up space, then adds another reminder to the list.
      // => The new reminder is kept, and the list and both reminders are uploaded.
      @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
      @Test(.taskLocal($quota, 0))
      func addReminderAfterListFailedToSaveWithQuotaExceeded() async throws {
        try await userDatabase.userWrite { db in
          try db.seed {
            RemindersList(id: 1, title: "Personal")
          }
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        syncEngine.private.database.state.withValue { $0.quota = .max }
        try await userDatabase.userWrite { db in
          try Reminder.insert { Reminder(id: 1, title: "Get milk", remindersListID: 1) }
            .execute(db)
        }
        try await syncEngine.processPendingRecordZoneChanges(scope: .private)

        let reminders = try await userDatabase.read { db in
          try Reminder.order(by: \.id).fetchAll(db)
        }
        expectNoDifference(
          reminders,
          [Reminder(id: 1, title: "Get milk", remindersListID: 1)]
        )
        assertInlineSnapshot(of: container, as: .customDump) {
          """
          MockCloudContainer(
            privateCloudDatabase: MockCloudDatabase(
              databaseScope: .private,
              storage: [
                [0]: CKRecord(
                  recordID: CKRecord.ID(1:reminders/zone/__defaultOwner__),
                  recordType: "reminders",
                  parent: CKReference(recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__)),
                  share: nil,
                  id: 1,
                  isCompleted: 0,
                  remindersListID: 1,
                  title: "Get milk"
                ),
                [1]: CKRecord(
                  recordID: CKRecord.ID(1:remindersLists/zone/__defaultOwner__),
                  recordType: "remindersLists",
                  parent: nil,
                  share: nil,
                  id: 1,
                  title: "Personal"
                )
              ]
            ),
            sharedCloudDatabase: MockCloudDatabase(
              databaseScope: .shared,
              storage: []
            )
          )
          """
        }
      }
    }
  }
#endif

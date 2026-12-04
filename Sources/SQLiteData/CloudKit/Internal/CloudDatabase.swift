#if canImport(CloudKit)
  public import CloudKit
  import OrderedCollections

  package protocol CloudDatabase: AnyObject, Hashable, Sendable {
    var databaseScope: CKDatabase.Scope { get }

    func record(for recordID: CKRecord.ID) async throws -> CKRecord

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func records(
      for ids: [CKRecord.ID],
      desiredKeys: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>]

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func modifyRecords(
      saving recordsToSave: [CKRecord],
      deleting recordIDsToDelete: [CKRecord.ID],
      savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
      atomically: Bool
    ) async throws -> (
      saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
      deleteResults: [CKRecord.ID: Result<Void, any Error>]
    )

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func modifyRecordZones(
      saving recordZonesToSave: [CKRecordZone],
      deleting recordZoneIDsToDelete: [CKRecordZone.ID]
    ) async throws -> (
      saveResults: [CKRecordZone.ID: Result<CKRecordZone, any Error>],
      deleteResults: [CKRecordZone.ID: Result<Void, any Error>]
    )

    /// The IDs and types of every record currently in a zone, fetched without a change token and
    /// without any fields.
    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func allRecordIDs(
      inZone zoneID: CKRecordZone.ID
    ) async throws -> [(recordID: CKRecord.ID, recordType: CKRecord.RecordType)]
  }

  extension CloudDatabase {
    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func modifyRecords(
      saving recordsToSave: [CKRecord],
      deleting recordIDsToDelete: [CKRecord.ID]
    ) async throws -> (
      saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
      deleteResults: [CKRecord.ID: Result<Void, any Error>]
    ) {
      try await modifyRecords(
        saving: recordsToSave,
        deleting: recordIDsToDelete,
        savePolicy: .ifServerRecordUnchanged,
        atomically: true
      )
    }

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    package func records(
      for ids: [CKRecord.ID]
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
      try await records(for: ids, desiredKeys: nil)
    }

    @available(iOS 16, macOS 13, tvOS 16, watchOS 9, *)
    package func records(
      for ids: [CKRecord.ID],
      batchSize: Int = 150,
      forEachBatch body: ([CKRecord.ID: Result<CKRecord, any Error>]) async throws -> Void
    ) async throws {
      for start in stride(from: 0, to: ids.count, by: batchSize) {
        let batch = Array(ids[start..<min(start + batchSize, ids.count)])
        try await body(withRateLimiting { try await records(for: batch) })
      }
    }
  }

  extension CKDatabase: CloudDatabase {
    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    package func allRecordIDs(
      inZone zoneID: CKRecordZone.ID
    ) async throws -> [(recordID: CKRecord.ID, recordType: CKRecord.RecordType)] {
      var recordTypesByID: OrderedDictionary<CKRecord.ID, CKRecord.RecordType> = [:]
      var changeToken: CKServerChangeToken?
      var moreComing = true
      while moreComing {
        let changes = try await recordZoneChanges(
          inZoneWith: zoneID,
          since: changeToken,
          desiredKeys: []
        )
        for (recordID, result) in changes.modificationResultsByID {
          recordTypesByID[recordID] = try result.get().record.recordType
        }
        for deletion in changes.deletions {
          recordTypesByID[deletion.recordID] = nil
        }
        changeToken = changes.changeToken
        moreComing = changes.moreComing
      }
      return recordTypesByID.map { (recordID: $0.key, recordType: $0.value) }
    }
  }

  final class AnyCloudDatabase: CloudDatabase {
    let rawValue: any CloudDatabase
    init(_ rawValue: any CloudDatabase) {
      self.rawValue = rawValue
    }

    var databaseScope: CKDatabase.Scope {
      rawValue.databaseScope
    }

    func record(for recordID: CKRecord.ID) async throws -> CKRecord {
      try await rawValue.record(for: recordID)
    }

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func records(
      for ids: [CKRecord.ID],
      desiredKeys: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
      try await rawValue.records(for: ids, desiredKeys: desiredKeys)
    }

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func modifyRecords(
      saving recordsToSave: [CKRecord],
      deleting recordIDsToDelete: [CKRecord.ID],
      savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
      atomically: Bool
    ) async throws -> (
      saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
      deleteResults: [CKRecord.ID: Result<Void, any Error>]
    ) {
      try await rawValue.modifyRecords(
        saving: recordsToSave,
        deleting: recordIDsToDelete,
        savePolicy: savePolicy,
        atomically: atomically
      )
    }

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func modifyRecordZones(
      saving recordZonesToSave: [CKRecordZone],
      deleting recordZoneIDsToDelete: [CKRecordZone.ID]
    ) async throws -> (
      saveResults: [CKRecordZone.ID: Result<CKRecordZone, any Error>],
      deleteResults: [CKRecordZone.ID: Result<Void, any Error>]
    ) {
      try await rawValue.modifyRecordZones(
        saving: recordZonesToSave,
        deleting: recordZoneIDsToDelete
      )
    }

    @available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
    func allRecordIDs(
      inZone zoneID: CKRecordZone.ID
    ) async throws -> [(recordID: CKRecord.ID, recordType: CKRecord.RecordType)] {
      try await rawValue.allRecordIDs(inZone: zoneID)
    }

    static func == (lhs: AnyCloudDatabase, rhs: AnyCloudDatabase) -> Bool {
      lhs.rawValue === rhs.rawValue
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(ObjectIdentifier(rawValue))
    }
  }
#endif

import CloudKit
import FeedProtocol
import UserNotifications

/// The notifications shown for requests, each found by the request record its CloudKit push
/// names.
enum RequestNotifications {
    /// The request record a notification is for.
    static func recordID(of notification: UNNotification) -> CKRecord.ID? {
        (CKNotification(fromRemoteNotificationDictionary: notification.request.content.userInfo) as? CKQueryNotification)?.recordID
    }

    /// Takes down the delivered notifications `isOver` picks.
    static func remove(where isOver: (CKRecord.ID, UNNotification) -> Bool) async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications().filter { note in
            recordID(of: note).map { isOver($0, note) } ?? false
        }.map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    /// Takes down the delivered notifications, among those `consider` picks, whose request
    /// records say they're over: answered, timed out or deleted. It reads each record itself,
    /// so it doesn't depend on a fetch of the zone having caught up.
    static func removeOver(in db: CKDatabase, where consider: (CKRecord.ID, UNNotification) -> Bool) async {
        let ids = await UNUserNotificationCenter.current().deliveredNotifications().compactMap { note in
            recordID(of: note).flatMap { consider($0, note) ? $0 : nil }
        }
        guard !ids.isEmpty,
              let results = try? await db.records(for: ids, desiredKeys: [CloudFeed.Item.item, CloudFeed.Item.note])
        else { return }
        let over = Set(results.compactMap { id, result -> CKRecord.ID? in
            switch result {
            case .success(let record):
                let expires = PairingSecrets.macField(CloudFeed.Item.item, of: record).flatMap(FeedItem.parse)?.expires
                return PairingSecrets.macField(CloudFeed.Item.note, of: record) != nil || (expires.map { $0 < Date() } ?? false) ? id : nil
            case .failure(let error):
                return (error as? CKError)?.code == .unknownItem ? id : nil
            }
        })
        await remove { id, _ in over.contains(id) }
    }
}

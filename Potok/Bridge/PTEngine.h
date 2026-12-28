#import <Foundation/Foundation.h>

// Objective-C face of the libtorrent session. No C++ leaks out of here.
// Every call is asynchronous on a private serial queue unless noted; delegate
// methods and completion blocks always arrive on the main thread.

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PTState) {
    PTStateCheckingResume = 0,
    PTStateChecking,
    PTStateMetadata,
    PTStateDownloading,
    PTStateFinished,
    PTStateSeeding,
} NS_SWIFT_NAME(EngineState);

typedef NS_OPTIONS(NSUInteger, PTDetailSections) {
    PTDetailPieces   = 1 << 0,
    PTDetailFiles    = 1 << 1,
    PTDetailPeers    = 1 << 2,
    PTDetailTrackers = 1 << 3,
} NS_SWIFT_NAME(DetailSections);

/// Immutable status of one torrent at one instant.
NS_SWIFT_SENDABLE NS_SWIFT_NAME(EngineSnapshot)
@interface PTSnapshot : NSObject
@property (nonatomic, readonly, copy) NSString *key;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *savePath;
@property (nonatomic, readonly, copy, nullable) NSString *errorMessage;
@property (nonatomic, readonly) PTState state;
@property (nonatomic, readonly) BOOL isPaused;        // stopped by the user or an error
@property (nonatomic, readonly) BOOL isQueued;        // waiting for a slot
@property (nonatomic, readonly) BOOL hasMetadata;
@property (nonatomic, readonly) BOOL isSequential;
@property (nonatomic, readonly) BOOL isMoving;
@property (nonatomic, readonly) BOOL isPreview;       // magnet being inspected, not yet accepted
@property (nonatomic, readonly) BOOL isPrivate;
@property (nonatomic, readonly) double progress;
@property (nonatomic, readonly) int64_t bytesWanted;
@property (nonatomic, readonly) int64_t bytesDone;
@property (nonatomic, readonly) int64_t bytesTotal;
@property (nonatomic, readonly) int64_t allTimeDownload;
@property (nonatomic, readonly) int64_t allTimeUpload;
@property (nonatomic, readonly) NSInteger downloadRate;
@property (nonatomic, readonly) NSInteger uploadRate;
@property (nonatomic, readonly) NSInteger downloadLimit;
@property (nonatomic, readonly) NSInteger uploadLimit;
@property (nonatomic, readonly) NSInteger connectedSeeds;
@property (nonatomic, readonly) NSInteger connectedPeers;
@property (nonatomic, readonly) NSInteger swarmSeeds;  // -1 when no tracker told us
@property (nonatomic, readonly) NSInteger swarmPeers;  // -1 when no tracker told us
@property (nonatomic, readonly) NSInteger knownPeers;
@property (nonatomic, readonly) double availability;   // distributed copies, -1 when unknown
@property (nonatomic, readonly) NSInteger queuePosition;
@property (nonatomic, readonly) NSInteger pieceCount;
@property (nonatomic, readonly) NSInteger pieceLength;
@property (nonatomic, readonly) NSTimeInterval addedTime;
@property (nonatomic, readonly) NSTimeInterval completedTime;
@property (nonatomic, readonly) NSTimeInterval lastSeenComplete;
@property (nonatomic, readonly) NSInteger activeSeconds;
@property (nonatomic, readonly) NSInteger seedingSeconds;
/// PTRowBuckets bytes; each is how full that stretch of the torrent is, 0–255.
@property (nonatomic, readonly, copy) NSData *pieceMap;
@end

extern const NSInteger PTRowBuckets NS_SWIFT_NAME(engineRowBuckets);

NS_SWIFT_SENDABLE NS_SWIFT_NAME(EngineSessionStats)
@interface PTSessionStats : NSObject
@property (nonatomic, readonly) NSInteger dhtNodes;
@property (nonatomic, readonly) NSInteger peers;
@property (nonatomic, readonly) NSInteger listenPort;      // 0 when not listening
@property (nonatomic, readonly) BOOL portMapped;
@property (nonatomic, readonly) BOOL hasIncoming;
@property (nonatomic, readonly) int64_t payloadDownloaded; // this session
@property (nonatomic, readonly) int64_t payloadUploaded;
@property (nonatomic, readonly, copy, nullable) NSString *externalAddress;
@property (nonatomic, readonly, copy, nullable) NSString *listenError;
@end

NS_SWIFT_SENDABLE NS_SWIFT_NAME(EngineFile)
@interface PTFile : NSObject
@property (nonatomic, readonly) NSInteger index;
@property (nonatomic, readonly, copy) NSString *path;      // relative to the save path
@property (nonatomic, readonly) int64_t size;
@property (nonatomic, readonly) BOOL isPadding;
@end

NS_SWIFT_SENDABLE NS_SWIFT_NAME(EnginePeer)
@interface PTPeer : NSObject
@property (nonatomic, readonly, copy) NSString *address;
@property (nonatomic, readonly, copy) NSString *client;
@property (nonatomic, readonly, copy) NSString *transport; // TCP, µTP, WebRTC, Web
@property (nonatomic, readonly) double progress;
@property (nonatomic, readonly) NSInteger downloadRate;
@property (nonatomic, readonly) NSInteger uploadRate;
@property (nonatomic, readonly) BOOL isSeed;
@property (nonatomic, readonly) BOOL isEncrypted;
@property (nonatomic, readonly) BOOL isIncoming;
@property (nonatomic, readonly) BOOL isConnecting;
@property (nonatomic, readonly) BOOL chokesUs;
@end

NS_SWIFT_SENDABLE NS_SWIFT_NAME(EngineTracker)
@interface PTTracker : NSObject
@property (nonatomic, readonly, copy) NSString *url;
@property (nonatomic, readonly) NSInteger tier;
@property (nonatomic, readonly) BOOL isWorking;
@property (nonatomic, readonly) BOOL isUpdating;
@property (nonatomic, readonly) BOOL hasContacted;
@property (nonatomic, readonly) NSInteger failures;
@property (nonatomic, readonly) NSInteger seeds;            // -1 unknown
@property (nonatomic, readonly) NSInteger peers;            // -1 unknown
@property (nonatomic, readonly) NSInteger nextAnnounce;     // seconds from now
@property (nonatomic, readonly, copy, nullable) NSString *message;
@end

/// Expensive per-torrent data, fetched only for the torrent on screen.
NS_SWIFT_SENDABLE NS_SWIFT_NAME(EngineDetails)
@interface PTDetails : NSObject
@property (nonatomic, readonly) PTDetailSections sections;
/// One byte per cell. Top two bits: 0 nobody has it, 1 peers have it, 2 in flight, 3 done.
/// Low six bits: how much of the cell we already hold, 0–63.
@property (nonatomic, readonly, copy) NSData *cells;
@property (nonatomic, readonly, copy) NSData *fileProgress;   // int64 per file
@property (nonatomic, readonly, copy) NSData *filePriorities; // uint8 per file
@property (nonatomic, readonly, copy) NSArray<PTPeer *> *peers;
@property (nonatomic, readonly, copy) NSArray<PTTracker *> *trackers;
@end

NS_SWIFT_SENDABLE NS_SWIFT_NAME(EngineMetadata)
@interface PTMetadata : NSObject
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *infoHash;
@property (nonatomic, readonly, copy) NSString *comment;
@property (nonatomic, readonly, copy) NSArray<PTFile *> *files;
@property (nonatomic, readonly) int64_t totalSize;
@property (nonatomic, readonly) NSInteger trackerCount;
@property (nonatomic, readonly) BOOL isPrivate;
@end

NS_SWIFT_SENDABLE NS_SWIFT_NAME(EngineConfig)
@interface PTConfig : NSObject
@property (nonatomic) NSInteger port;
@property (nonatomic) NSInteger downloadLimit;        // bytes/s, 0 = unlimited
@property (nonatomic) NSInteger uploadLimit;
@property (nonatomic) NSInteger maxConnections;
@property (nonatomic) NSInteger activeDownloads;
@property (nonatomic) NSInteger activeSeeds;
@property (nonatomic) BOOL enableDHT;
@property (nonatomic) BOOL enableLSD;
@property (nonatomic) BOOL enablePortMapping;
@property (nonatomic) BOOL enableUTP;
@property (nonatomic) BOOL requireEncryption;
@property (nonatomic) BOOL anonymousMode;
/// Loopback-only session used by tests: no DHT, no router, no outside traffic.
@property (nonatomic) BOOL isolated;
@end

NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(EngineDelegate)
@protocol PTEngineDelegate <NSObject>
- (void)engineDidUpdate:(NSArray<PTSnapshot *> *)snapshots;
- (void)engineDidUpdateStats:(PTSessionStats *)stats;
- (void)engineDidRemove:(NSString *)key;
- (void)engineDidFinish:(NSString *)key;
- (void)engineDidReceiveMetadata:(NSString *)key;
- (void)engineDidFail:(NSString *)key message:(NSString *)message;
@end

NS_SWIFT_SENDABLE NS_SWIFT_NAME(TorrentEngine)
@interface PTEngine : NSObject

- (instancetype)initWithStateDirectory:(NSURL *)directory config:(PTConfig *)config NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, weak, nullable) id<PTEngineDelegate> delegate;

/// Restores the session and saved torrents. Call once, after folder access is in place.
- (void)start;
/// Saves everything and tears the session down.
- (void)shutdownWithCompletion:(void (^NS_SWIFT_UI_ACTOR)(void))completion NS_SWIFT_DISABLE_ASYNC;
- (void)applyConfig:(PTConfig *)config;
/// Asks for changed torrents and session statistics; replies through the delegate.
- (void)poll;
- (void)saveAll;

// Synchronous, safe from any thread.
+ (nullable PTMetadata *)metadataFromTorrentData:(NSData *)data error:(NSError **)error;
+ (nullable PTMetadata *)metadataFromMagnet:(NSString *)magnet error:(NSError **)error;
/// Hashes `source` and returns a .torrent. Slow; used by tests.
+ (nullable NSData *)createTorrentForPath:(NSString *)source pieceLength:(NSInteger)pieceLength error:(NSError **)error;

/// `priorities` holds one entry per file (0 skip, 4 normal, 7 high); nil downloads everything.
/// The completion receives the new key, or an error. A duplicate reports PTErrorDuplicate
/// with the existing key under PTErrorKeyKey, after merging trackers.
- (void)addTorrentData:(NSData *)data
              savePath:(NSString *)savePath
            priorities:(nullable NSArray<NSNumber *> *)priorities
                paused:(BOOL)paused
            sequential:(BOOL)sequential
         extraTrackers:(NSArray<NSString *> *)extraTrackers
            completion:(void (^NS_SWIFT_UI_ACTOR)(NSString *_Nullable key, NSError *_Nullable error))completion NS_SWIFT_DISABLE_ASYNC;
/// With `preview`, only metadata is fetched until acceptPreview: is called.
- (void)addMagnet:(NSString *)magnet
         savePath:(NSString *)savePath
          preview:(BOOL)preview
    extraTrackers:(NSArray<NSString *> *)extraTrackers
       completion:(void (^NS_SWIFT_UI_ACTOR)(NSString *_Nullable key, NSError *_Nullable error))completion NS_SWIFT_DISABLE_ASYNC;
- (void)acceptPreview:(NSString *)key
             savePath:(NSString *)savePath
           priorities:(nullable NSArray<NSNumber *> *)priorities
               paused:(BOOL)paused
           sequential:(BOOL)sequential;

- (void)pause:(NSArray<NSString *> *)keys;
- (void)resume:(NSArray<NSString *> *)keys;
- (void)forceStart:(NSArray<NSString *> *)keys;
/// Forgets the torrents. Downloaded files stay where they are.
- (void)remove:(NSArray<NSString *> *)keys;
- (void)recheck:(NSArray<NSString *> *)keys;
- (void)reannounce:(NSArray<NSString *> *)keys;
- (void)move:(NSString *)key toPath:(NSString *)path;
- (void)setSequential:(BOOL)sequential keys:(NSArray<NSString *> *)keys;
- (void)setDownloadLimit:(NSInteger)down uploadLimit:(NSInteger)up keys:(NSArray<NSString *> *)keys;
- (void)setPriority:(NSInteger)priority files:(NSIndexSet *)files key:(NSString *)key;
- (void)addTrackers:(NSArray<NSString *> *)urls key:(NSString *)key;
- (void)moveInQueue:(NSArray<NSString *> *)keys toTop:(BOOL)top NS_SWIFT_NAME(moveInQueue(_:toTop:));
/// Test hook: connect straight to an address.
- (void)connect:(NSString *)key host:(NSString *)host port:(NSInteger)port;

- (void)fetchDetails:(NSString *)key
            sections:(PTDetailSections)sections
           cellCount:(NSInteger)cellCount
          completion:(void (^NS_SWIFT_UI_ACTOR)(PTDetails *_Nullable details))completion NS_SWIFT_DISABLE_ASYNC;
- (void)fetchFiles:(NSString *)key
        completion:(void (^NS_SWIFT_UI_ACTOR)(NSArray<PTFile *> *files))completion NS_SWIFT_DISABLE_ASYNC;
- (void)fetchMagnetLink:(NSString *)key
             completion:(void (^NS_SWIFT_UI_ACTOR)(NSString *_Nullable link))completion NS_SWIFT_DISABLE_ASYNC;

@end

extern NSErrorDomain const PTErrorDomain NS_SWIFT_NAME(engineErrorDomain);
extern NSString *const PTErrorKeyKey NS_SWIFT_NAME(engineErrorKeyKey);
typedef NS_ENUM(NSInteger, PTErrorCode) {
    PTErrorInvalid = 1,
    PTErrorDuplicate = 2,
    PTErrorRejected = 3,
} NS_SWIFT_NAME(EngineErrorCode);

NS_ASSUME_NONNULL_END

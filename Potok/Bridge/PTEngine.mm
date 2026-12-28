#import "PTEngine.h"
#import <Security/Security.h>
#import <sys/resource.h>

#include <chrono>
#include <map>
#include <string>
#include <unordered_map>
#include <vector>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/error_code.hpp>
#include <libtorrent/fingerprint.hpp>
#include <libtorrent/hex.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/peer_info.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/session_stats.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_flags.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/write_resume_data.hpp>
#pragma clang diagnostic pop

const NSInteger PTRowBuckets = 128;
NSErrorDomain const PTErrorDomain = @"app.potok.engine";
NSString *const PTErrorKeyKey = @"PTErrorKey";

#pragma mark - Value objects

@interface PTSnapshot ()
@property (nonatomic, copy) NSString *key, *name, *savePath;
@property (nonatomic, copy, nullable) NSString *errorMessage;
@property (nonatomic) PTState state;
@property (nonatomic) BOOL isPaused, isQueued, hasMetadata, isSequential, isMoving, isPreview, isPrivate;
@property (nonatomic) double progress, availability;
@property (nonatomic) int64_t bytesWanted, bytesDone, bytesTotal, allTimeDownload, allTimeUpload;
@property (nonatomic) NSInteger downloadRate, uploadRate, downloadLimit, uploadLimit;
@property (nonatomic) NSInteger connectedSeeds, connectedPeers, swarmSeeds, swarmPeers, knownPeers;
@property (nonatomic) NSInteger queuePosition, pieceCount, pieceLength, activeSeconds, seedingSeconds;
@property (nonatomic) NSTimeInterval addedTime, completedTime, lastSeenComplete;
@property (nonatomic, copy) NSData *pieceMap;
@end
@implementation PTSnapshot
@end

@interface PTSessionStats ()
@property (nonatomic) NSInteger dhtNodes, peers, listenPort;
@property (nonatomic) BOOL portMapped, hasIncoming;
@property (nonatomic) int64_t payloadDownloaded, payloadUploaded;
@property (nonatomic, copy, nullable) NSString *externalAddress, *listenError;
@end
@implementation PTSessionStats
@end

@interface PTFile ()
@property (nonatomic) NSInteger index;
@property (nonatomic, copy) NSString *path;
@property (nonatomic) int64_t size;
@property (nonatomic) BOOL isPadding;
@end
@implementation PTFile
@end

@interface PTPeer ()
@property (nonatomic, copy) NSString *address, *client, *transport;
@property (nonatomic) double progress;
@property (nonatomic) NSInteger downloadRate, uploadRate;
@property (nonatomic) BOOL isSeed, isEncrypted, isIncoming, isConnecting, chokesUs;
@end
@implementation PTPeer
@end

@interface PTTracker ()
@property (nonatomic, copy) NSString *url;
@property (nonatomic, copy, nullable) NSString *message;
@property (nonatomic) NSInteger tier, failures, seeds, peers, nextAnnounce;
@property (nonatomic) BOOL isWorking, isUpdating, hasContacted;
@end
@implementation PTTracker
@end

@interface PTDetails ()
@property (nonatomic) PTDetailSections sections;
@property (nonatomic, copy) NSData *cells, *fileProgress, *filePriorities;
@property (nonatomic, copy) NSArray<PTPeer *> *peers;
@property (nonatomic, copy) NSArray<PTTracker *> *trackers;
@end
@implementation PTDetails
@end

@interface PTMetadata ()
@property (nonatomic, copy) NSString *name, *infoHash, *comment;
@property (nonatomic, copy) NSArray<PTFile *> *files;
@property (nonatomic) int64_t totalSize;
@property (nonatomic) NSInteger trackerCount;
@property (nonatomic) BOOL isPrivate;
@end
@implementation PTMetadata
@end

@implementation PTConfig
@end

#pragma mark - Helpers

namespace {

// Torrents in the wild carry names in any encoding; never return nil.
NSString *str(std::string_view s) {
    NSString *r = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    if (!r) r = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSISOLatin1StringEncoding];
    return r ?: @"";
}

std::string hashKey(lt::info_hash_t const &ih) {
    return ih.has_v1() ? lt::aux::to_hex(ih.v1) : lt::aux::to_hex(ih.v2);
}

NSError *makeError(PTErrorCode code, NSString *message, NSString *key = nil) {
    NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: message} mutableCopy];
    if (key) info[PTErrorKeyKey] = key;
    return [NSError errorWithDomain:PTErrorDomain code:code userInfo:info];
}

NSArray<PTFile *> *fileList(lt::torrent_info const &ti) {
    auto const &fs = ti.layout();
    NSMutableArray *files = [NSMutableArray arrayWithCapacity:(NSUInteger)fs.num_files()];
    for (auto i : fs.file_range()) {
        PTFile *f = [PTFile new];
        f.index = static_cast<int>(i);
        f.path = str(fs.file_path(i));
        f.size = fs.file_size(i);
        f.isPadding = fs.pad_file_at(i);
        [files addObject:f];
    }
    return files;
}

NSData *rowMap(lt::torrent_status const &st) {
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)PTRowBuckets];
    auto *out = static_cast<uint8_t *>(d.mutableBytes);
    int const n = st.pieces.size();
    if (st.is_seeding || (n > 0 && st.pieces.all_set())) {
        memset(out, 255, (size_t)PTRowBuckets);
    } else if (n > 0 && !st.pieces.none_set()) {
        for (int b = 0; b < PTRowBuckets; ++b) {
            int const lo = int(int64_t(b) * n / PTRowBuckets);
            int const hi = std::max(lo + 1, int(int64_t(b + 1) * n / PTRowBuckets));
            int have = 0;
            for (int p = lo; p < hi; ++p) have += st.pieces.get_bit(lt::piece_index_t(p)) ? 1 : 0;
            out[b] = uint8_t(255 * have / (hi - lo));
        }
    }
    return d;
}

lt::settings_pack makeSettings(PTConfig *c, bool initial) {
    using sp = lt::settings_pack;
    sp s;
    if (initial) {
        s.set_str(sp::user_agent, "Potok/1.0 libtorrent/" LIBTORRENT_VERSION);
        s.set_str(sp::peer_fingerprint, lt::generate_fingerprint("PK", 1, 0, 0, 0));
        s.set_int(sp::alert_mask, lt::alert_category::error | lt::alert_category::status
                  | lt::alert_category::storage | lt::alert_category::port_mapping);
        s.set_int(sp::alert_queue_size, 20000);

        // Reach peers quickly: dial hard at the start, then settle.
        s.set_int(sp::connection_speed, 120);
        s.set_int(sp::torrent_connect_boost, 100);
        s.set_int(sp::peer_connect_timeout, 8);
        s.set_int(sp::handshake_timeout, 8);
        s.set_int(sp::min_reconnect_time, 15);
        s.set_bool(sp::smooth_connects, false);
        s.set_bool(sp::announce_to_all_tiers, true);
        s.set_bool(sp::announce_to_all_trackers, true);

        // Keep fast links and NVMe busy.
        s.set_int(sp::max_out_request_queue, 2000);
        s.set_int(sp::max_allowed_in_request_queue, 4000);
        s.set_int(sp::request_queue_time, 4);
        s.set_int(sp::send_buffer_watermark, 4 * 1024 * 1024);
        s.set_int(sp::send_buffer_low_watermark, 512 * 1024);
        s.set_int(sp::send_buffer_watermark_factor, 150);
        s.set_int(sp::max_queued_disk_bytes, 64 * 1024 * 1024);
        s.set_int(sp::checking_mem_usage, 2048);
        s.set_int(sp::file_pool_size, 256);
        int const cores = int(NSProcessInfo.processInfo.activeProcessorCount);
        s.set_int(sp::aio_threads, std::clamp(cores, 4, 12));
        s.set_int(sp::hashing_threads, std::clamp(cores / 2, 2, 6));
        s.set_int(sp::mixed_mode_algorithm, sp::prefer_tcp);

        s.set_bool(sp::dont_count_slow_torrents, true);
        s.set_int(sp::active_limit, 2000);
        s.set_int(sp::active_checking, 2);
        s.set_int(sp::active_dht_limit, 500);
        s.set_int(sp::active_lsd_limit, 200);
        s.set_int(sp::active_tracker_limit, 2000);
        s.set_int(sp::auto_manage_startup, 20);
        s.set_int(sp::auto_manage_interval, 10);
        s.set_int(sp::stop_tracker_timeout, 1);
        s.set_str(sp::dht_bootstrap_nodes, c.isolated ? "" :
                  "dht.libtorrent.org:25401,router.bittorrent.com:6881,"
                  "router.utorrent.com:6881,dht.transmissionbt.com:6881");
    }

    std::string const port = std::to_string(c.port);
    s.set_str(sp::listen_interfaces, c.isolated ? "127.0.0.1:" + port : "0.0.0.0:" + port + ",[::]:" + port);
    s.set_int(sp::download_rate_limit, int(std::min<NSInteger>(c.downloadLimit, INT_MAX)));
    s.set_int(sp::upload_rate_limit, int(std::min<NSInteger>(c.uploadLimit, INT_MAX)));
    s.set_int(sp::connections_limit, int(c.maxConnections));
    s.set_int(sp::active_downloads, int(c.activeDownloads));
    s.set_int(sp::active_seeds, int(c.activeSeeds));
    s.set_bool(sp::enable_dht, c.enableDHT && !c.isolated);
    s.set_bool(sp::enable_lsd, c.enableLSD && !c.isolated);
    s.set_bool(sp::enable_upnp, c.enablePortMapping && !c.isolated);
    s.set_bool(sp::enable_natpmp, c.enablePortMapping && !c.isolated);
    s.set_bool(sp::enable_outgoing_utp, c.enableUTP);
    s.set_bool(sp::enable_incoming_utp, c.enableUTP);
    s.set_bool(sp::anonymous_mode, c.anonymousMode);
    int const policy = c.requireEncryption ? sp::pe_forced : sp::pe_enabled;
    s.set_int(sp::out_enc_policy, policy);
    s.set_int(sp::in_enc_policy, policy);
    s.set_int(sp::allowed_enc_level, c.requireEncryption ? sp::pe_rc4 : sp::pe_both);
    return s;
}

// The bundled OpenSSL has no certificate store of its own, so hand it the system roots.
void exportSystemRoots(NSURL *directory) {
    CFArrayRef anchors = nullptr;
    if (SecTrustCopyAnchorCertificates(&anchors) != errSecSuccess || !anchors) return;
    NSMutableString *pem = [NSMutableString new];
    for (id cert in (__bridge NSArray *)anchors) {
        NSData *der = CFBridgingRelease(SecCertificateCopyData((__bridge SecCertificateRef)cert));
        if (!der) continue;
        [pem appendFormat:@"-----BEGIN CERTIFICATE-----\n%@\n-----END CERTIFICATE-----\n",
         [der base64EncodedStringWithOptions:NSDataBase64Encoding64CharacterLineLength | NSDataBase64EncodingEndLineWithLineFeed]];
    }
    CFRelease(anchors);
    NSURL *file = [directory URLByAppendingPathComponent:@"roots.pem"];
    if ([pem writeToURL:file atomically:YES encoding:NSASCIIStringEncoding error:nil])
        setenv("SSL_CERT_FILE", file.fileSystemRepresentation, 1);
}

struct Entry {
    lt::torrent_handle handle;
    bool preview = false;
    bool priv = false;
    int pieceLength = 0;
    bool restoredPieces = false;
    bool needsRecheck = false;
    std::string storageError;
};

auto constexpr statusFlags = lt::torrent_handle::query_pieces | lt::torrent_handle::query_name
    | lt::torrent_handle::query_save_path | lt::torrent_handle::query_distributed_copies
    | lt::torrent_handle::query_last_seen_complete | lt::torrent_handle::query_accurate_download_counters;

int64_t metric(lt::span<std::int64_t const> c, int idx) { return idx >= 0 && idx < c.size() ? c[idx] : 0; }

} // namespace

#pragma mark - Engine

static void applyStart(lt::add_torrent_params &p, BOOL paused, BOOL sequential);
static std::vector<lt::download_priority_t> priorityVector(NSArray<NSNumber *> *priorities);

@implementation PTEngine {
    dispatch_queue_t _q;
    NSURL *_dir, *_torrentDir;
    PTConfig *_config;
    std::unique_ptr<lt::session> _ses;
    std::map<std::string, Entry> _entries;
    std::unordered_map<lt::torrent_handle, std::string> _keys;
    int _pendingSaves;
    BOOL _portMapped;
    NSString *_externalAddress, *_listenError;
}

- (instancetype)initWithStateDirectory:(NSURL *)directory config:(PTConfig *)config {
    if ((self = [super init])) {
        _q = dispatch_queue_create("app.potok.engine", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        _dir = directory;
        _torrentDir = [directory URLByAppendingPathComponent:@"Torrents" isDirectory:YES];
        _config = config;
    }
    return self;
}

/// Runs on the engine queue once the session exists; a stale handle must never take the app down.
- (void)run:(void (^)(void))block {
    dispatch_async(_q, ^{
        if (!self->_ses) return;
        try { block(); }
        catch (std::exception const &e) { NSLog(@"engine: %s", e.what()); }
    });
}

/// Like run:, for calls that owe the caller an answer: `work` returns it, and a missing session
/// or an exception still produces a reply (nil), so nobody waits forever.
- (void)answer:(void (^)(id _Nullable))reply with:(id _Nullable (^)(void))work {
    dispatch_async(_q, ^{
        id result = nil;
        if (self->_ses) {
            try { result = work(); }
            catch (std::exception const &e) { NSLog(@"engine: %s", e.what()); }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ reply(result); });
    });
}

- (Entry *)entry:(NSString *)key {
    auto it = _entries.find(key.UTF8String);
    return it != _entries.end() && it->second.handle.is_valid() ? &it->second : nullptr;
}

- (void)each:(NSArray<NSString *> *)keys do:(void (^)(Entry &e))block {
    [self run:^{
        for (NSString *k in keys)
            if (Entry *e = [self entry:k]) block(*e);
        self->_ses->post_torrent_updates(statusFlags);
    }];
}

- (void)notify:(void (^)(id<PTEngineDelegate> d))block {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (id<PTEngineDelegate> d = self.delegate) block(d);
    });
}

#pragma mark Lifecycle

- (void)start {
    dispatch_async(_q, ^{
        if (self->_ses) return;
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtURL:self->_torrentDir withIntermediateDirectories:YES attributes:nil error:nil];

        rlimit lim;
        if (getrlimit(RLIMIT_NOFILE, &lim) == 0 && lim.rlim_cur < 8192) {
            lim.rlim_cur = std::min<rlim_t>(8192, lim.rlim_max);
            setrlimit(RLIMIT_NOFILE, &lim);
        }
        exportSystemRoots(self->_dir);

        lt::session_params params;
        if (NSData *saved = [NSData dataWithContentsOfURL:[self->_dir URLByAppendingPathComponent:@"session.dat"]]) {
            try {
                params = lt::read_session_params({static_cast<char const *>(saved.bytes), (long)saved.length},
                                                 lt::session_handle::save_dht_state);
            } catch (std::exception const &) { params = {}; }
        }
        params.settings = makeSettings(self->_config, true);
        self->_ses = std::make_unique<lt::session>(std::move(params));

        __weak PTEngine *weak = self;
        dispatch_queue_t q = self->_q;
        self->_ses->set_alert_notify([weak, q] { dispatch_async(q, ^{ [weak drain]; }); });

        for (NSURL *url in [fm contentsOfDirectoryAtURL:self->_torrentDir includingPropertiesForKeys:nil options:0 error:nil]) {
            if (![url.pathExtension isEqualToString:@"resume"]) continue;
            NSData *data = [NSData dataWithContentsOfURL:url];
            lt::error_code ec;
            auto p = lt::read_resume_data({static_cast<char const *>(data.bytes), (long)data.length}, ec);
            if (ec) { NSLog(@"engine: unreadable resume file %@", url.lastPathComponent); continue; }
            p.flags |= lt::torrent_flags::update_subscribe;
            // Upload-only is a transient disk error state, not a user preference.
            p.flags &= ~(lt::torrent_flags::need_save_resume | lt::torrent_flags::upload_mode);
            [self insert:std::move(p) preview:false error:nil];
        }
        self->_ses->post_torrent_updates(statusFlags);
        self->_ses->post_session_stats();
    });
}

- (void)shutdownWithCompletion:(void (^)(void))completion {
    dispatch_async(_q, ^{
        if (self->_ses) {
            try {
                self->_ses->pause();
                for (auto it = self->_entries.begin(); it != self->_entries.end();) {
                    if (it->second.preview) {
                        self->_keys.erase(it->second.handle);
                        self->_ses->remove_torrent(it->second.handle, lt::session_handle::delete_partfile);
                        it = self->_entries.erase(it);
                    } else ++it;
                }
                [self saveEntries];
                auto const deadline = std::chrono::steady_clock::now() + std::chrono::seconds(8);
                while (self->_pendingSaves > 0 && std::chrono::steady_clock::now() < deadline) {
                    self->_ses->wait_for_alert(std::chrono::milliseconds(200));
                    [self drain];
                }
                [self saveSession];
            } catch (std::exception const &e) { NSLog(@"engine shutdown: %s", e.what()); }
            self->_ses->set_alert_notify([] {});
            self->_ses.reset(); // joins the network and disk threads
        }
        dispatch_async(dispatch_get_main_queue(), completion);
    });
}

- (void)applyConfig:(PTConfig *)config {
    [self run:^{
        self->_config = config;
        self->_ses->apply_settings(makeSettings(config, false));
    }];
}

- (void)poll {
    [self run:^{
        self->_ses->post_torrent_updates(statusFlags);
        self->_ses->post_session_stats();
    }];
}

- (void)saveAll {
    [self run:^{ [self saveEntries]; [self saveSession]; }];
}

- (void)saveSession {
    auto buf = lt::write_session_params_buf(_ses->session_state(lt::session_handle::save_dht_state),
                                            lt::session_handle::save_dht_state);
    [[NSData dataWithBytes:buf.data() length:buf.size()]
     writeToURL:[_dir URLByAppendingPathComponent:@"session.dat"] atomically:YES];
}

- (void)saveEntries {
    for (auto &[key, e] : _entries)
        if (!e.preview) [self save:e always:false];
}

- (void)save:(Entry &)e always:(bool)always {
    if (!e.handle.is_valid() || e.needsRecheck) return;
    auto flags = lt::torrent_handle::save_info_dict;
    if (!always) flags |= lt::torrent_handle::only_if_modified;
    e.handle.save_resume_data(flags);
    ++_pendingSaves;
}

- (NSURL *)resumeURL:(std::string const &)key {
    return [_torrentDir URLByAppendingPathComponent:[str(key) stringByAppendingPathExtension:@"resume"]];
}

#pragma mark Alerts

- (void)drain {
    if (!_ses) return;
    std::vector<lt::alert *> alerts;
    _ses->pop_alerts(&alerts);
    for (lt::alert *a : alerts) {
        try { [self handle:a]; }
        catch (std::exception const &e) { NSLog(@"engine alert: %s", e.what()); }
    }
}

- (void)handle:(lt::alert *)a {
    auto keyOf = [&](lt::torrent_handle const &h) -> std::string {
        auto it = _keys.find(h);
        return it == _keys.end() ? std::string() : it->second;
    };
    auto fail = [&](lt::torrent_handle const &h, std::string const &msg) {
        std::string const key = keyOf(h);
        if (key.empty()) return;
        NSString *k = str(key), *m = str(msg);
        [self notify:^(id<PTEngineDelegate> d) { [d engineDidFail:k message:m]; }];
    };

    if (auto *u = lt::alert_cast<lt::state_update_alert>(a)) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:u->status.size()];
        for (auto const &st : u->status) {
            auto it = _entries.find(keyOf(st.handle));
            if (it != _entries.end()) [out addObject:[self snapshot:st key:it->first entry:it->second]];
        }
        if (out.count) [self notify:^(id<PTEngineDelegate> d) { [d engineDidUpdate:out]; }];
    } else if (auto *s = lt::alert_cast<lt::session_stats_alert>(a)) {
        [self handleStats:s->counters()];
    } else if (auto *r = lt::alert_cast<lt::save_resume_data_alert>(a)) {
        --_pendingSaves;
        std::string const key = keyOf(r->handle);
        auto it = _entries.find(key);
        if (it == _entries.end() || it->second.needsRecheck) return;
        auto buf = lt::write_resume_data_buf(r->params);
        [[NSData dataWithBytes:buf.data() length:buf.size()] writeToURL:[self resumeURL:key] atomically:YES];
    } else if (lt::alert_cast<lt::save_resume_data_failed_alert>(a)) {
        --_pendingSaves;
    } else if (auto *m = lt::alert_cast<lt::metadata_received_alert>(a)) {
        std::string const key = keyOf(m->handle);
        auto it = _entries.find(key);
        if (it == _entries.end()) return;
        [self learn:it->second];
        if (!it->second.preview) [self save:it->second always:true];
        _ses->post_torrent_updates(statusFlags);
    } else if (auto *f = lt::alert_cast<lt::torrent_finished_alert>(a)) {
        std::string const key = keyOf(f->handle);
        auto it = _entries.find(key);
        if (it == _entries.end() || it->second.preview) return;
        [self save:it->second always:true];
        _ses->post_torrent_updates(statusFlags);
        NSString *k = str(key);
        [self notify:^(id<PTEngineDelegate> d) { [d engineDidFinish:k]; }];
    } else if (auto *r = lt::alert_cast<lt::fastresume_rejected_alert>(a)) {
        auto it = _entries.find(keyOf(r->handle));
        if (it == _entries.end() || !it->second.restoredPieces || !r->error) return;
        // A disconnected drive must not turn a good resume file into an empty one.
        auto &e = it->second;
        e.needsRecheck = true;
        e.storageError = r->error.message();
        e.handle.unset_flags(lt::torrent_flags::auto_managed);
        e.handle.pause();
        _ses->post_torrent_updates(statusFlags);
    } else if (auto *f = lt::alert_cast<lt::file_error_alert>(a)) {
        auto it = _entries.find(keyOf(f->handle));
        if (it == _entries.end()) return;
        // A failed write can leave libtorrent in upload-only mode with no st.errc.
        it->second.storageError = f->error.message();
        _ses->post_torrent_updates(statusFlags);
    } else if (lt::alert_cast<lt::torrent_error_alert>(a)) {
        _ses->post_torrent_updates(statusFlags);
    } else if (auto *e = lt::alert_cast<lt::storage_moved_failed_alert>(a)) {
        fail(e->handle, e->error.message());
    } else if (auto *mv = lt::alert_cast<lt::storage_moved_alert>(a)) {
        auto it = _entries.find(keyOf(mv->handle));
        if (it != _entries.end()) [self save:it->second always:true];
        _ses->post_torrent_updates(statusFlags);
    } else if (lt::alert_cast<lt::portmap_alert>(a)) {
        _portMapped = YES;
    } else if (auto *ip = lt::alert_cast<lt::external_ip_alert>(a)) {
        if (ip->external_address.is_v4() || !_externalAddress)
            _externalAddress = str(ip->external_address.to_string());
    } else if (auto *l = lt::alert_cast<lt::listen_failed_alert>(a)) {
        _listenError = str(l->error.message());
    } else if (lt::alert_cast<lt::listen_succeeded_alert>(a)) {
        _listenError = nil;
    }
}

- (void)handleStats:(lt::span<std::int64_t const>)c {
    static int const dht = lt::find_metric_idx("dht.dht_nodes");
    static int const peers = lt::find_metric_idx("peer.num_peers_connected");
    static int const incoming = lt::find_metric_idx("net.has_incoming_connections");
    static int const down = lt::find_metric_idx("net.recv_payload_bytes");
    static int const up = lt::find_metric_idx("net.sent_payload_bytes");
    PTSessionStats *s = [PTSessionStats new];
    s.dhtNodes = metric(c, dht);
    s.peers = metric(c, peers);
    s.hasIncoming = metric(c, incoming) != 0;
    s.payloadDownloaded = metric(c, down);
    s.payloadUploaded = metric(c, up);
    s.listenPort = _ses->is_listening() ? _ses->listen_port() : 0;
    s.portMapped = _portMapped;
    s.externalAddress = _externalAddress;
    s.listenError = _listenError;
    [self notify:^(id<PTEngineDelegate> d) { [d engineDidUpdateStats:s]; }];
}

- (PTSnapshot *)snapshot:(lt::torrent_status const &)st key:(std::string const &)key entry:(Entry const &)e {
    PTSnapshot *s = [PTSnapshot new];
    s.key = str(key);
    s.name = str(st.name);
    s.savePath = str(st.save_path);
    if (e.needsRecheck) s.errorMessage = str(e.storageError);
    else if (st.errc) s.errorMessage = str(st.errc.message());
    else if (bool(st.flags & lt::torrent_flags::upload_mode) && !e.storageError.empty())
        s.errorMessage = str(e.storageError);
    switch (st.state) {
        case lt::torrent_status::checking_files: s.state = PTStateChecking; break;
        case lt::torrent_status::downloading_metadata: s.state = PTStateMetadata; break;
        case lt::torrent_status::downloading: s.state = PTStateDownloading; break;
        case lt::torrent_status::finished: s.state = PTStateFinished; break;
        case lt::torrent_status::seeding: s.state = PTStateSeeding; break;
        default: s.state = PTStateCheckingResume; break;
    }
    bool const paused = bool(st.flags & lt::torrent_flags::paused);
    bool const managed = bool(st.flags & lt::torrent_flags::auto_managed);
    s.isPaused = paused && !managed;
    s.isQueued = paused && managed;
    s.hasMetadata = st.has_metadata;
    s.isSequential = bool(st.flags & lt::torrent_flags::sequential_download);
    s.isMoving = st.moving_storage;
    s.isPreview = e.preview;
    s.isPrivate = e.priv;
    s.bytesWanted = st.total_wanted;
    s.bytesDone = st.total_wanted_done;
    s.bytesTotal = st.total;
    bool const checking = st.state == lt::torrent_status::checking_files;
    s.progress = checking ? st.progress_ppm / 1e6
        : st.total_wanted > 0 ? double(st.total_wanted_done) / double(st.total_wanted)
        : (st.has_metadata && st.is_finished ? 1 : 0);
    s.allTimeDownload = st.all_time_download;
    s.allTimeUpload = st.all_time_upload;
    s.downloadRate = st.download_payload_rate;
    s.uploadRate = st.upload_payload_rate;
    s.downloadLimit = std::max(0, st.download_limit);
    s.uploadLimit = std::max(0, st.upload_limit);
    s.connectedSeeds = st.num_seeds;
    s.connectedPeers = st.num_peers;
    s.swarmSeeds = st.num_complete;
    s.swarmPeers = st.num_incomplete;
    s.knownPeers = st.list_peers;
    s.availability = st.distributed_full_copies < 0 ? -1 : st.distributed_full_copies + st.distributed_fraction / 1000.0;
    s.queuePosition = static_cast<int>(st.queue_position);
    s.pieceCount = st.pieces.size();
    s.pieceLength = e.pieceLength;
    s.addedTime = st.added_time;
    s.completedTime = st.completed_time;
    s.lastSeenComplete = st.last_seen_complete;
    s.activeSeconds = std::chrono::duration_cast<std::chrono::seconds>(st.active_duration).count();
    s.seedingSeconds = std::chrono::duration_cast<std::chrono::seconds>(st.seeding_duration).count();
    s.pieceMap = rowMap(st);
    return s;
}

#pragma mark Adding

+ (PTMetadata *)describe:(lt::add_torrent_params const &)p {
    PTMetadata *m = [PTMetadata new];
    m.infoHash = str(hashKey(p.info_hashes));
    m.trackerCount = (NSInteger)p.trackers.size();
    m.comment = str(p.comment);
    if (p.ti) {
        m.name = str(p.ti->name());
        m.files = fileList(*p.ti);
        m.totalSize = p.ti->total_size();
        m.isPrivate = p.ti->priv();
    } else {
        m.name = str(p.name);
        m.files = @[];
    }
    return m;
}

+ (PTMetadata *)metadataFromTorrentData:(NSData *)data error:(NSError **)error {
    lt::error_code ec;
    lt::load_torrent_limits limits;
    auto p = lt::load_torrent_buffer({static_cast<char const *>(data.bytes), (long)data.length}, ec, limits);
    if (ec || !p.ti) {
        if (error) *error = makeError(PTErrorInvalid, str(ec.message()));
        return nil;
    }
    if (!p.info_hashes.has_v1() && !p.info_hashes.has_v2()) p.info_hashes = p.ti->info_hashes();
    return [self describe:p];
}

+ (PTMetadata *)metadataFromMagnet:(NSString *)magnet error:(NSError **)error {
    lt::error_code ec;
    auto p = lt::parse_magnet_uri(magnet.UTF8String, ec);
    if (ec) {
        if (error) *error = makeError(PTErrorInvalid, str(ec.message()));
        return nil;
    }
    return [self describe:p];
}

+ (NSData *)createTorrentForPath:(NSString *)source pieceLength:(NSInteger)pieceLength error:(NSError **)error {
    try {
        lt::create_torrent t(lt::list_files(source.fileSystemRepresentation), int(pieceLength));
        t.set_creator("Potok");
        lt::set_piece_hashes(t, source.stringByDeletingLastPathComponent.fileSystemRepresentation);
        auto buf = t.generate_buf();
        return [NSData dataWithBytes:buf.data() length:buf.size()];
    } catch (std::exception const &e) {
        if (error) *error = makeError(PTErrorInvalid, @(e.what()));
        return nil;
    }
}

- (void)learn:(Entry &)e {
    if (auto ti = e.handle.torrent_file()) {
        e.pieceLength = ti->piece_length();
        e.priv = ti->priv();
    }
}

/// Adds to the session and the lookup tables. Returns the key, or nil with `error` set.
- (NSString *)insert:(lt::add_torrent_params &&)p preview:(bool)preview error:(NSError **)error {
    if (!p.info_hashes.has_v1() && !p.info_hashes.has_v2() && p.ti) p.info_hashes = p.ti->info_hashes();
    std::string const key = hashKey(p.info_hashes);
    lt::error_code ec;
    bool const restoredPieces = !p.have_pieces.empty() && !p.have_pieces.none_set();
    auto h = _ses->add_torrent(std::move(p), ec);
    if (ec) {
        if (error) *error = makeError(PTErrorRejected, str(ec.message()));
        return nil;
    }
    Entry e{h, preview};
    e.restoredPieces = restoredPieces;
    [self learn:e];
    _keys[h] = key;
    _entries[key] = e;
    return str(key);
}

- (void)add:(lt::add_torrent_params)params preview:(bool)preview extra:(NSArray<NSString *> *)extra
 completion:(void (^)(NSString *, NSError *))completion {
    __block auto p = std::move(params);
    [self answer:^(id r) {
        if ([r isKindOfClass:NSString.class]) completion(r, nil);
        else completion(nil, r ?: makeError(PTErrorRejected, NSLocalizedString(@"The torrent engine is not running.", @"Failed to start a torrent")));
    } with:^id {
        auto existing = p.info_hashes.has_v1() ? self->_ses->find_torrent(p.info_hashes.v1)
                                               : self->_ses->find_torrent(p.info_hashes.v2);
        if (existing.is_valid()) {
            auto known = self->_keys.find(existing);
            if (known != self->_keys.end()) {
                if (!self->_entries.at(known->second).priv) {
                    for (auto const &t : p.trackers) existing.add_tracker(lt::announce_entry(t));
                }
                NSString *k = str(known->second);
                if (self->_entries[known->second].preview && preview) return k;
                return makeError(PTErrorDuplicate, str(existing.status(lt::torrent_handle::query_name).name), k);
            }
        }
        if (!(p.ti && p.ti->priv())) {
            int tier = p.tracker_tiers.empty() ? 0 : *std::max_element(p.tracker_tiers.begin(), p.tracker_tiers.end()) + 1;
            p.tracker_tiers.resize(p.trackers.size(), 0);
            for (NSString *t in extra) {
                p.trackers.push_back(t.UTF8String);
                p.tracker_tiers.push_back(tier);
            }
        }
        NSError *err = nil;
        NSString *key = [self insert:std::move(p) preview:preview error:&err];
        if (!key) return err;
        if (!preview) [self save:self->_entries[key.UTF8String] always:true];
        self->_ses->post_torrent_updates(statusFlags);
        return key;
    }];
}

static void applyStart(lt::add_torrent_params &p, BOOL paused, BOOL sequential) {
    p.flags |= lt::torrent_flags::update_subscribe | lt::torrent_flags::duplicate_is_error;
    if (paused) {
        p.flags |= lt::torrent_flags::paused;
        p.flags &= ~lt::torrent_flags::auto_managed;
    } else {
        p.flags &= ~lt::torrent_flags::paused;
        p.flags |= lt::torrent_flags::auto_managed;
    }
    if (sequential) p.flags |= lt::torrent_flags::sequential_download;
}

static std::vector<lt::download_priority_t> priorityVector(NSArray<NSNumber *> *priorities) {
    std::vector<lt::download_priority_t> v;
    for (NSNumber *n in priorities) v.push_back(lt::download_priority_t(uint8_t(n.unsignedCharValue)));
    return v;
}

- (void)addTorrentData:(NSData *)data savePath:(NSString *)savePath priorities:(NSArray<NSNumber *> *)priorities
                paused:(BOOL)paused sequential:(BOOL)sequential extraTrackers:(NSArray<NSString *> *)extraTrackers
            completion:(void (^)(NSString *, NSError *))completion {
    lt::error_code ec;
    lt::load_torrent_limits limits;
    auto p = lt::load_torrent_buffer({static_cast<char const *>(data.bytes), (long)data.length}, ec, limits);
    if (ec || !p.ti) return completion(nil, makeError(PTErrorInvalid, str(ec.message())));
    p.info_hashes = p.ti->info_hashes();
    p.save_path = savePath.UTF8String;
    if (priorities) p.file_priorities = priorityVector(priorities);
    applyStart(p, paused, sequential);
    [self add:std::move(p) preview:false extra:extraTrackers completion:completion];
}

- (void)addMagnet:(NSString *)magnet savePath:(NSString *)savePath preview:(BOOL)preview
    extraTrackers:(NSArray<NSString *> *)extraTrackers completion:(void (^)(NSString *, NSError *))completion {
    lt::error_code ec;
    auto p = lt::parse_magnet_uri(magnet.UTF8String, ec);
    if (ec) return completion(nil, makeError(PTErrorInvalid, str(ec.message())));
    p.save_path = savePath.UTF8String;
    applyStart(p, NO, NO);
    if (preview) {
        // Outside the queue, so inspecting a link never waits for a slot.
        p.flags &= ~lt::torrent_flags::auto_managed;
        p.flags |= lt::torrent_flags::default_dont_download;
    }
    [self add:std::move(p) preview:preview extra:extraTrackers completion:completion];
}

- (void)acceptPreview:(NSString *)key savePath:(NSString *)savePath priorities:(NSArray<NSNumber *> *)priorities
               paused:(BOOL)paused sequential:(BOOL)sequential {
    [self each:@[key] do:^(Entry &e) {
        if (!e.preview) return;
        auto h = e.handle;
        if (h.status(lt::status_flags_t{}).has_metadata) {
            // With nothing selected the preview counts as finished, so libtorrent has already hung up
            // on every seed and would wait a minute before redialling. Start over with what we learned.
            auto p = h.get_resume_data(lt::torrent_handle::save_info_dict);
            p.save_path = savePath.UTF8String;
            p.file_priorities = priorityVector(priorities);
            p.piece_priorities.clear();
            p.have_pieces.clear();
            p.verified_pieces.clear();
            p.unfinished_pieces.clear();
            p.flags &= ~(lt::torrent_flags::default_dont_download | lt::torrent_flags::need_save_resume);
            applyStart(p, paused, sequential);
            std::string const k = key.UTF8String;
            self->_keys.erase(h);
            self->_entries.erase(k); // `e` is gone from here on
            self->_ses->remove_torrent(h, lt::session_handle::delete_partfile);
            NSError *error = nil;
            if ([self insert:std::move(p) preview:false error:&error]) [self save:self->_entries[k] always:true];
            else [self notify:^(id<PTEngineDelegate> d) {
                [d engineDidFail:key message:error.localizedDescription];
                [d engineDidRemove:key];
            }];
            return;
        }
        e.preview = false;
        if (h.status(lt::torrent_handle::query_save_path).save_path != savePath.UTF8String)
            h.move_storage(savePath.UTF8String, lt::move_flags_t::reset_save_path);
        h.unset_flags(lt::torrent_flags::default_dont_download);
        if (sequential) h.set_flags(lt::torrent_flags::sequential_download);
        if (paused) h.pause();
        else h.set_flags(lt::torrent_flags::auto_managed);
        [self save:e always:true];
    }];
}

#pragma mark Control

- (void)pause:(NSArray<NSString *> *)keys {
    [self each:keys do:^(Entry &e) {
        e.handle.unset_flags(lt::torrent_flags::auto_managed);
        e.handle.pause();
        [self save:e always:true];
    }];
}

- (void)resume:(NSArray<NSString *> *)keys { [self resume:keys managed:YES]; }
- (void)forceStart:(NSArray<NSString *> *)keys { [self resume:keys managed:NO]; }

- (void)resume:(NSArray<NSString *> *)keys managed:(BOOL)managed {
    [self each:keys do:^(Entry &e) {
        e.handle.clear_error();
        e.storageError.clear();
        e.handle.unset_flags(lt::torrent_flags::upload_mode | lt::torrent_flags::stop_when_ready);
        bool const check = e.needsRecheck;
        e.needsRecheck = false;
        if (check) e.handle.force_recheck();
        if (managed) e.handle.set_flags(lt::torrent_flags::auto_managed);
        else e.handle.unset_flags(lt::torrent_flags::auto_managed);
        e.handle.resume();
        if (!check) [self save:e always:true];
    }];
}

- (void)remove:(NSArray<NSString *> *)keys {
    [self run:^{
        for (NSString *k in keys) {
            auto it = self->_entries.find(k.UTF8String);
            if (it == self->_entries.end()) continue;
            auto h = it->second.handle;
            self->_keys.erase(h);
            [NSFileManager.defaultManager removeItemAtURL:[self resumeURL:it->first] error:nil];
            self->_entries.erase(it);
            if (h.is_valid()) self->_ses->remove_torrent(h, lt::session_handle::delete_partfile);
            [self notify:^(id<PTEngineDelegate> d) { [d engineDidRemove:k]; }];
        }
    }];
}

- (void)recheck:(NSArray<NSString *> *)keys {
    [self each:keys do:^(Entry &e) {
        auto const flags = e.handle.flags();
        if (!e.handle.status(lt::status_flags_t{}).has_metadata) return;
        bool const paused = bool(flags & lt::torrent_flags::paused) && !bool(flags & lt::torrent_flags::auto_managed);
        e.handle.clear_error();
        e.storageError.clear();
        e.needsRecheck = false;
        e.handle.unset_flags(lt::torrent_flags::upload_mode);
        e.handle.force_recheck();
        if (paused) {
            // Checking requires a running torrent. Stop again before any transfer.
            e.handle.set_flags(lt::torrent_flags::stop_when_ready);
            e.handle.resume();
        }
    }];
}

- (void)reannounce:(NSArray<NSString *> *)keys {
    [self each:keys do:^(Entry &e) {
        e.handle.force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval);
        if (!e.priv) { e.handle.force_dht_announce(); e.handle.force_lsd_announce(); }
    }];
}

- (void)move:(NSString *)key toPath:(NSString *)path {
    [self each:@[key] do:^(Entry &e) { e.handle.move_storage(path.UTF8String, lt::move_flags_t::fail_if_exist); }];
}

- (void)setSequential:(BOOL)sequential keys:(NSArray<NSString *> *)keys {
    [self each:keys do:^(Entry &e) {
        e.handle.set_flags(sequential ? lt::torrent_flags::sequential_download : lt::torrent_flags_t{},
                           lt::torrent_flags::sequential_download);
    }];
}

- (void)setDownloadLimit:(NSInteger)down uploadLimit:(NSInteger)up keys:(NSArray<NSString *> *)keys {
    [self each:keys do:^(Entry &e) {
        e.handle.set_download_limit(int(down));
        e.handle.set_upload_limit(int(up));
    }];
}

- (void)setPriority:(NSInteger)priority files:(NSIndexSet *)files key:(NSString *)key {
    [self each:@[key] do:^(Entry &e) {
        auto &h = e.handle;
        [files enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *) {
            h.file_priority(lt::file_index_t(int(i)), lt::download_priority_t(uint8_t(priority)));
        }];
        [self save:e always:true];
    }];
}

- (void)addTrackers:(NSArray<NSString *> *)urls key:(NSString *)key {
    [self each:@[key] do:^(Entry &e) {
        for (NSString *u in urls) e.handle.add_tracker(lt::announce_entry(u.UTF8String));
        e.handle.force_reannounce();
        [self save:e always:true];
    }];
}

- (void)moveInQueue:(NSArray<NSString *> *)keys toTop:(BOOL)top {
    NSArray *ordered = top ? keys.reverseObjectEnumerator.allObjects : keys;
    [self each:ordered do:^(Entry &e) {
        if (top) e.handle.queue_position_top(); else e.handle.queue_position_bottom();
    }];
}

- (void)connect:(NSString *)key host:(NSString *)host port:(NSInteger)port {
    [self each:@[key] do:^(Entry &e) {
        e.handle.connect_peer({lt::make_address(host.UTF8String), uint16_t(port)});
    }];
}

#pragma mark Details

- (void)fetchDetails:(NSString *)key sections:(PTDetailSections)sections cellCount:(NSInteger)cellCount
          completion:(void (^)(PTDetails *))completion {
    [self answer:completion with:^id {
        Entry *e = [self entry:key];
        return e ? [self details:e->handle sections:sections cells:int(cellCount)] : nil;
    }];
}

- (PTDetails *)details:(lt::torrent_handle const &)h sections:(PTDetailSections)sections cells:(int)cells {
    PTDetails *d = [PTDetails new];
    d.sections = sections;
    d.cells = d.fileProgress = d.filePriorities = [NSData data];
    d.peers = @[];
    d.trackers = @[];

    if (sections & PTDetailPieces) d.cells = [self cells:h count:cells];
    if (sections & PTDetailFiles) {
        if (auto ti = h.torrent_file()) {
            size_t const n = size_t(ti->layout().num_files());
            auto progress = h.file_progress();
            progress.resize(n);
            d.fileProgress = [NSData dataWithBytes:progress.data() length:n * sizeof(int64_t)];
            auto prios = h.get_file_priorities();
            prios.resize(n, lt::default_priority);
            NSMutableData *pd = [NSMutableData dataWithLength:n];
            for (size_t i = 0; i < n; ++i) static_cast<uint8_t *>(pd.mutableBytes)[i] = static_cast<uint8_t>(prios[i]);
            d.filePriorities = pd;
        }
    }
    if (sections & PTDetailPeers) {
        std::vector<lt::peer_info> v;
        h.get_peer_info(v);
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:v.size()];
        for (auto const &pi : v) {
            PTPeer *p = [PTPeer new];
            auto const ep = pi.remote_endpoint();
            std::string const ip = ep.address().to_string();
            p.address = str((ep.address().is_v6() ? "[" + ip + "]" : ip) + ":" + std::to_string(ep.port()));
            p.client = str(pi.client);
            p.transport = pi.connection_type == lt::peer_info::web_seed ? @"HTTP"
                : (pi.flags & lt::peer_info::utp_socket) ? @"µTP" : @"TCP";
            p.progress = pi.progress_ppm / 1e6;
            p.downloadRate = pi.payload_down_speed;
            p.uploadRate = pi.payload_up_speed;
            p.isSeed = bool(pi.flags & lt::peer_info::seed);
            p.isEncrypted = bool(pi.flags & (lt::peer_info::rc4_encrypted | lt::peer_info::plaintext_encrypted));
            p.isIncoming = !(pi.flags & lt::peer_info::outgoing_connection);
            p.isConnecting = bool(pi.flags & (lt::peer_info::connecting | lt::peer_info::handshake));
            p.chokesUs = bool(pi.flags & lt::peer_info::remote_choked);
            [out addObject:p];
        }
        d.peers = out;
    }
    if (sections & PTDetailTrackers) {
        NSMutableArray *out = [NSMutableArray new];
        auto const now = lt::clock_type::now();
        for (auto const &t : h.trackers()) {
            PTTracker *o = [PTTracker new];
            o.url = str(t.url);
            o.tier = t.tier;
            o.seeds = o.peers = -1;
            o.failures = INT_MAX;
            // A tracker is contacted once per local interface and hash version; report the best outcome.
            for (auto const &ep : t.endpoints) {
                for (auto const &ih : ep.info_hashes) {
                    // An interface with no route to the tracker (IPv6, usually) says nothing about the tracker.
                    if (ih.last_error == lt::errors::announce_skipped) continue;
                    bool const contacted = ih.start_sent || ih.fails > 0 || ih.last_error;
                    o.isUpdating = o.isUpdating || ih.updating;
                    if (!contacted) continue;
                    o.hasContacted = YES;
                    if (ih.fails == 0 && !ih.last_error) o.isWorking = YES;
                    o.failures = std::min<NSInteger>(o.failures, ih.fails);
                    o.seeds = std::max<NSInteger>(o.seeds, ih.scrape_complete);
                    o.peers = std::max<NSInteger>(o.peers, ih.scrape_incomplete);
                    auto const next = std::chrono::duration_cast<std::chrono::seconds>(ih.next_announce - now).count();
                    if (next > 0) o.nextAnnounce = o.nextAnnounce > 0 ? std::min<NSInteger>(o.nextAnnounce, next) : next;
                    if (!ih.message.empty()) o.message = str(ih.message);
                    else if (ih.last_error && !o.message) o.message = str(ih.last_error.message());
                }
            }
            if (o.failures == INT_MAX) o.failures = 0;
            [out addObject:o];
        }
        d.trackers = out;
    }
    return d;
}

- (NSData *)cells:(lt::torrent_handle const &)h count:(int)maxCells {
    auto const st = h.status(lt::torrent_handle::query_pieces);
    auto ti = h.torrent_file();
    if (!ti || maxCells <= 0) return [NSData data];
    int const n = ti->num_pieces();
    int const cells = std::min(n, maxCells);
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)cells];
    auto *out = static_cast<uint8_t *>(data.mutableBytes);
    if (st.is_seeding) { memset(out, 0xff, size_t(cells)); return data; }

    std::vector<int> avail;
    h.piece_availability(avail);
    std::vector<bool> active(size_t(n), false);
    for (auto const &pp : h.get_download_queue()) active[size_t(static_cast<int>(pp.piece_index))] = true;

    for (int c = 0; c < cells; ++c) {
        int const lo = int(int64_t(c) * n / cells), hi = std::max(lo + 1, int(int64_t(c + 1) * n / cells));
        int have = 0; bool busy = false, reachable = true;
        for (int p = lo; p < hi; ++p) {
            if (p < st.pieces.size() && st.pieces.get_bit(lt::piece_index_t(p))) { ++have; continue; }
            busy = busy || active[size_t(p)];
            if (size_t(p) >= avail.size() || avail[size_t(p)] == 0) reachable = false;
        }
        int const state = have == hi - lo ? 3 : busy ? 2 : reachable ? 1 : 0;
        out[c] = uint8_t(state << 6 | 63 * have / (hi - lo));
    }
    return data;
}

- (void)fetchFiles:(NSString *)key completion:(void (^)(NSArray<PTFile *> *))completion {
    [self answer:^(id files) { completion(files ?: @[]); } with:^id {
        Entry *e = [self entry:key];
        auto ti = e ? e->handle.torrent_file() : nullptr;
        return ti ? fileList(*ti) : nil;
    }];
}

- (void)fetchMagnetLink:(NSString *)key completion:(void (^)(NSString *))completion {
    [self answer:completion with:^id {
        Entry *e = [self entry:key];
        return e ? str(lt::make_magnet_uri(e->handle.get_resume_data())) : nil;
    }];
}

@end

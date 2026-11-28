//! The second connection a share opens into the call's room.
use livekit::e2ee::key_provider::{KeyProvider, KeyProviderOptions};
use livekit::e2ee::manager::E2eeManager;
use livekit::e2ee::{E2eeOptions, EncryptionType};
use livekit::prelude::*;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

/// The ceiling of a share connection's estimate: the highest cap a share can
/// be given, so that it only lifts libwebrtc's 5 Mbps limit on probes.
const SHARE_CONNECTION_MAX_BPS: u32 = 100_000_000;

/// Join the room this token is for, encrypting with the call's key.
///
/// `with_shared_key` is right here and not in the app: a share publishes and
/// subscribes to nothing, so it never needs anyone else's key — and the app's
/// per-participant mode exists only so a bot can be given a different one.
pub(crate) async fn connect(
    livekit_url: &str,
    livekit_token: &str,
    e2ee_key: &[u8],
    e2ee_key_index: i32,
) -> Result<Room, String> {
    let mut room_options = encrypted_options(e2ee_key, e2ee_key_index);
    // While nobody watches the share, the server tells it to stop sending
    // the picture, and libwebrtc stops encoding it.
    room_options.dynacast = true;
    // libwebrtc probes a sender's path while it sends less than its estimate
    // only for screen content, and a pre-encoded share must be camera content
    // (repeated frames would break its chain). Without probes a share that
    // went still, or whose estimate fell, climbed back only as fast as it sent.
    // And with no ceiling of the connection's own it never probes above
    // 5 Mbps, so this one is as high as any share's cap: the probes then stop
    // at twice what the share may send (Rift's fork, RIFT.md). Not while
    // nobody watches and the stream is stopped: a probe queued then goes out
    // with the next viewer's first picture, at twice the estimate. A ceiling
    // set from the share's cap would hold back a share whose cap was raised,
    // since it is set only when the connection is made.
    room_options.rtc_config.periodic_alr_bandwidth_probing = true;
    room_options.rtc_config.max_bitrate_bps = Some(SHARE_CONNECTION_MAX_BPS);

    let (room, events) = Room::connect(livekit_url, livekit_token, room_options)
        .await
        .map_err(|e| format!("Failed to connect to LiveKit: {e:?}"))?;
    keep_key_index_pinned(room.e2ee_manager().clone(), events, e2ee_key_index);
    Ok(room)
}

/// Room options that encrypt and decrypt with the call's key, in its slot.
///
/// A watch connection (`crate::watching`) receives with these too: in shared
/// mode a frame names the slot it was sealed under, and every member's share
/// is sealed with the channel key, so one ring reads them all.
pub(crate) fn encrypted_options(e2ee_key: &[u8], e2ee_key_index: i32) -> RoomOptions {
    let key_provider =
        KeyProvider::with_shared_key(KeyProviderOptions::default(), e2ee_key.to_vec());
    key_provider.set_shared_key(e2ee_key.to_vec(), e2ee_key_index);

    // `RoomOptions` is non-exhaustive upstream, so it is built and then set
    // rather than written as a literal.
    let mut room_options = RoomOptions::default();
    room_options.encryption = Some(E2eeOptions {
        encryption_type: EncryptionType::Gcm,
        key_provider,
    });
    room_options
}

/// Point every cryptor at the slot the room is actually reading, every time
/// one is made.
///
/// The Rust SDK creates a sender's frame cryptor and never sets its key index,
/// so it encrypts into libwebrtc's default slot 0 — while every Rift client
/// looks this identity up at `keyVersion % 16`. The share then publishes
/// happily and decrypts for nobody: the sharer sees "sharing", the room sees a
/// black tile or silence, and nothing anywhere reports an error.
///
/// Not once after publishing, which is what this used to be: a reconnect
/// republishes every track with a fresh cryptor back on slot 0, so a share that
/// survived the server restarting went on to scramble for everyone. The SDK
/// makes the cryptor before it announces the publish, so the event is late
/// enough. The task ends when the room closes and its event channel with it.
fn keep_key_index_pinned(
    e2ee: E2eeManager,
    mut events: tokio::sync::mpsc::UnboundedReceiver<RoomEvent>,
    e2ee_key_index: i32,
) {
    tokio::spawn(async move {
        while let Some(event) = events.recv().await {
            if matches!(
                event,
                RoomEvent::LocalTrackPublished { .. } | RoomEvent::Reconnected
            ) {
                for (_, cryptor) in e2ee.frame_cryptors() {
                    cryptor.set_key_index(e2ee_key_index);
                }
            }
        }
    });
}

/// How long a share whose connection gave out waits for the call to take it
/// along before it ends. The call's own connection usually gives out in the
/// same outage, and joins again by itself, and its next join moves the share
/// into the new room ([`crate::screenshare::session::move_to`]), which on
/// Wayland spares the user the desktop's picker. A share left in a call that
/// stayed up has nobody coming for it, and would go on capturing into nothing.
const GAVE_OUT_WAIT: Duration = Duration::from_secs(30);

/// A share's hold on one connection. Let go when the share stops or moves to
/// another, so what the connection left behind does after that is not taken
/// for the share's: a move into the same LiveKit joins under the same
/// identity, and the server throws the old connection out.
#[derive(Clone)]
pub(crate) struct Held(Arc<AtomicBool>);

impl Held {
    pub(crate) fn new() -> Self {
        Self(Arc::new(AtomicBool::new(true)))
    }

    pub(crate) fn let_go(&self) {
        self.0.store(false, Ordering::SeqCst);
    }

    /// For a move that could not join the new room, and keeps this one.
    pub(crate) fn take_back(&self) {
        self.0.store(true, Ordering::SeqCst);
    }

    pub(crate) fn is_held(&self) -> bool {
        self.0.load(Ordering::SeqCst)
    }
}

/// Whether `event` says the connection gave out by itself: its reconnect
/// gave up, or the server ended it. Not a close of our own, which says
/// so too, on every stop and every move.
pub(crate) fn gave_out(event: &RoomEvent) -> bool {
    matches!(
        event,
        RoomEvent::Disconnected { reason }
            if *reason != livekit::DisconnectReason::ClientInitiated
    )
}

/// After a connection gave out: whether the share still holds it once the
/// call has had [`GAVE_OUT_WAIT`] to take the share along, and the share
/// should end.
pub(crate) async fn still_held_after_giving_out(held: &Held) -> bool {
    tokio::time::sleep(GAVE_OUT_WAIT).await;
    held.is_held()
}

/// The share connection's publication of `source`, looked up by what it is
/// rather than by the sid it was published under: a full reconnect publishes
/// every track again under a new one (the SDK's `handle_restarted`), and a
/// sid kept from before then finds nothing for the rest of the share.
pub(crate) fn published(
    participant: &LocalParticipant,
    source: TrackSource,
) -> Option<LocalTrackPublication> {
    participant
        .track_publications()
        .into_values()
        .find(|publication| publication.source() == source)
}

/// Take every publication of `source` off the share connection. A connection
/// carries one picture and one sound, so all of them are what is meant, the
/// ones a reconnect or an aborted publish left as well.
pub(crate) async fn unpublish_every(participant: &LocalParticipant, source: TrackSource) {
    for (sid, publication) in participant.track_publications() {
        if publication.source() != source {
            continue;
        }
        if let Err(e) = participant.unpublish_track(&sid).await {
            log::warn!("share: unpublishing a {source:?} track: {e:?}");
        }
    }
}

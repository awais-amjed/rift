//! Which GPU encodes a Wayland share. The picture is on the GPU that draws the
//! screen, so that is the one to encode on: NVIDIA's only when it draws alone.
//! On a hybrid laptop Intel or AMD drives the screen, and VAAPI there keeps
//! coming first (`ffmpeg.rs`, `candidates`), on the card with the display
//! before any other Intel or AMD one ([`vaapi_order`]). A watched share decodes
//! by the same rule ([`watch_decoder`]), so its picture is drawn where it lies.

use std::path::{Path, PathBuf};

const NVIDIA: u16 = 0x10de;
const INTEL: u16 = 0x8086;
const AMD: u16 = 0x1002;

/// One card, as the kernel lists it.
pub(crate) struct DrmCard {
    pub vendor: u16,
    pub connected: bool,
    pub render_node: Option<String>,
}

/// Where a Wayland share's DMA-BUFs go.
pub(crate) struct DmabufTarget {
    pub render_node: String,
    /// Offer the modifiers EGL imports only as external too, which NVENC's GL
    /// path samples and VAAPI's import cannot take.
    pub external_modifiers: bool,
}

/// Where an encoder's DMA-BUFs go, if it takes them at all: an NVENC whose GL
/// side failed still has its node, and takes none.
pub(crate) fn target_for(
    render_node: Option<&str>,
    nvenc: bool,
    takes_dmabuf: bool,
) -> Option<DmabufTarget> {
    if !takes_dmabuf {
        return None;
    }
    Some(DmabufTarget {
        render_node: render_node?.to_owned(),
        external_modifiers: nvenc,
    })
}

/// The device an encoder opens on. A render node is what opens NVENC's GL side,
/// which only a share on Rift's stream reads: with GPU capture off in settings
/// NVENC gets none, so that switch keeps a share out of EGL and CUDA's GL interop
/// altogether, and the first look at what the GPU encodes stays out too. VAAPI
/// always needs its node.
pub(crate) fn encoder_device<T>(device: Option<T>, nvenc: bool, gl_side: bool) -> Option<T> {
    device.filter(|_| !nvenc || gl_side)
}

/// The NVIDIA card's render node when it has a connected display and no Intel
/// or AMD card does. `None` keeps today's order.
pub(crate) fn nvidia_draws_the_screen(cards: &[DrmCard]) -> Option<&str> {
    let other_draws = cards
        .iter()
        .any(|card| card.connected && matches!(card.vendor, INTEL | AMD));
    if other_draws {
        return None;
    }
    cards
        .iter()
        .find(|card| card.vendor == NVIDIA && card.connected)?
        .render_node
        .as_deref()
}

/// The GPU a watched share decodes on, and how it is reached.
#[derive(Debug, PartialEq, Eq)]
pub(crate) enum WatchDecoder<'a> {
    /// Intel's or AMD's render node, through VAAPI: its pictures go to the
    /// runner as DMA-BUFs.
    Vaapi(&'a str),
    /// NVIDIA's, through CUDA: its pictures are copied into the runner's GL
    /// textures, which needs GL on the same card.
    Cuda(&'a str),
}

/// Where a watched share decodes: on the GPU that draws the screen, so the
/// picture stays on the GPU that draws it. NVIDIA's only when it draws alone,
/// as for sharing. `None` when no card that draws has a render node.
pub(crate) fn watch_decoder(cards: &[DrmCard]) -> Option<WatchDecoder<'_>> {
    if let Some(node) = nvidia_draws_the_screen(cards) {
        return Some(WatchDecoder::Cuda(node));
    }
    intel_or_amd_drawing(cards).map(WatchDecoder::Vaapi)
}

/// The render node of the Intel or AMD card that draws the screen, the one
/// with a display first. `None` when NVIDIA draws alone, or there is none.
fn intel_or_amd_drawing(cards: &[DrmCard]) -> Option<&str> {
    if nvidia_draws_the_screen(cards).is_some() {
        return None;
    }
    let ours = |card: &&DrmCard| matches!(card.vendor, INTEL | AMD) && card.render_node.is_some();
    cards
        .iter()
        .filter(ours)
        .find(|card| card.connected)
        .or_else(|| cards.iter().find(ours))?
        .render_node
        .as_deref()
}

/// VAAPI's render nodes, sorted, in the order to try them: an Intel or AMD
/// card with a display first, the rest as they were. On a desktop with an
/// Intel iGPU beside an AMD card the iGPU often has the lower node, and
/// encoding there brought the compositor's buffers across from the other GPU,
/// or failed to and read them from memory.
pub(crate) fn vaapi_order(nodes: &mut [PathBuf], cards: &[DrmCard]) {
    let draws = |node: &PathBuf| {
        cards.iter().any(|card| {
            card.connected
                && matches!(card.vendor, INTEL | AMD)
                && card.render_node.as_deref().map(Path::new) == Some(node.as_path())
        })
    };
    if let Some(first) = nodes.iter().position(draws) {
        nodes[..=first].rotate_right(1);
    }
}

/// The cards in `/sys/class/drm`.
pub(crate) fn read_cards() -> Vec<DrmCard> {
    read_cards_under(Path::new("/sys/class/drm"))
}

fn read_cards_under(root: &Path) -> Vec<DrmCard> {
    let Ok(entries) = std::fs::read_dir(root) else {
        return Vec::new();
    };
    let names: Vec<String> = entries
        .flatten()
        .filter_map(|entry| entry.file_name().into_string().ok())
        .collect();
    let is_card = |name: &&String| {
        name.strip_prefix("card")
            .is_some_and(|rest| !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_digit()))
    };
    names
        .iter()
        .filter(is_card)
        .filter_map(|card| {
            let device = root.join(card).join("device");
            let vendor = std::fs::read_to_string(device.join("vendor")).ok()?;
            let vendor = u16::from_str_radix(vendor.trim().trim_start_matches("0x"), 16).ok()?;
            let connector = format!("{card}-");
            let connected = names
                .iter()
                .filter(|name| name.starts_with(&connector))
                .any(|name| {
                    std::fs::read_to_string(root.join(name).join("status"))
                        .is_ok_and(|status| status.trim() == "connected")
                });
            let render_node = std::fs::read_dir(device.join("drm"))
                .ok()?
                .flatten()
                .filter_map(|entry| entry.file_name().into_string().ok())
                .find(|name| name.starts_with("renderD"))
                .map(|name| format!("/dev/dri/{name}"));
            Some(DrmCard {
                vendor,
                connected,
                render_node,
            })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_encoder_taking_dmabufs_names_its_gpu() {
        let vaapi = target_for(Some("/dev/dri/renderD129"), false, true).unwrap();
        assert_eq!(vaapi.render_node, "/dev/dri/renderD129");
        assert!(!vaapi.external_modifiers);
        let nvenc = target_for(Some("/dev/dri/renderD128"), true, true).unwrap();
        assert_eq!(nvenc.render_node, "/dev/dri/renderD128");
        assert!(nvenc.external_modifiers);
    }

    #[test]
    fn an_encoder_taking_no_dmabufs_has_no_target() {
        // An NVENC whose GL side failed still has its node.
        assert!(target_for(Some("/dev/dri/renderD128"), true, false).is_none());
        // An NVENC on a screen another GPU draws has none.
        assert!(target_for(None, true, false).is_none());
    }

    #[test]
    fn nvenc_gets_its_node_only_for_its_gl_side() {
        assert_eq!(encoder_device(Some("node"), true, true), Some("node"));
        assert_eq!(encoder_device(Some("node"), true, false), None);
        assert_eq!(encoder_device(None::<&str>, true, true), None);
    }

    #[test]
    fn vaapi_always_gets_its_node() {
        assert_eq!(encoder_device(Some("node"), false, false), Some("node"));
        assert_eq!(encoder_device(Some("node"), false, true), Some("node"));
    }

    /// A `/sys/class/drm` as the kernel lays it out: each card a folder with
    /// its vendor and render node, each connector a folder beside the cards.
    struct SysTree(std::path::PathBuf);

    impl SysTree {
        fn new(name: &str) -> Self {
            let root = std::env::temp_dir().join(format!("rift-drm-{name}-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&root);
            std::fs::create_dir_all(&root).unwrap();
            Self(root)
        }

        fn card(&self, card: &str, vendor: &str, node: &str) {
            let drm = self.0.join(card).join("device/drm").join(node);
            std::fs::create_dir_all(&drm).unwrap();
            std::fs::write(self.0.join(card).join("device/vendor"), vendor).unwrap();
        }

        fn connector(&self, name: &str, status: &str) {
            std::fs::create_dir_all(self.0.join(name)).unwrap();
            std::fs::write(self.0.join(name).join("status"), status).unwrap();
        }
    }

    impl Drop for SysTree {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn read_cards_finds_the_nvidia_card_drawing_alone() {
        let tree = SysTree::new("alone");
        tree.card("card0", "0x8086\n", "renderD128");
        tree.connector("card0-eDP-1", "disconnected\n");
        tree.card("card1", "0x10de\n", "renderD129");
        tree.connector("card1-DP-1", "connected\n");
        // Neither version nor a connector is a card.
        std::fs::create_dir_all(tree.0.join("version")).unwrap();
        let cards = read_cards_under(&tree.0);
        assert_eq!(cards.len(), 2);
        assert_eq!(nvidia_draws_the_screen(&cards), Some("/dev/dri/renderD129"));
    }

    #[test]
    fn read_cards_does_not_give_card10s_connector_to_card1() {
        let tree = SysTree::new("ten");
        tree.card("card1", "0x10de\n", "renderD128");
        tree.connector("card1-DP-1", "disconnected\n");
        tree.card("card10", "0x1002\n", "renderD129");
        tree.connector("card10-HDMI-A-1", "connected\n");
        let cards = read_cards_under(&tree.0);
        let nvidia = cards.iter().find(|card| card.vendor == NVIDIA).unwrap();
        assert!(!nvidia.connected);
        assert_eq!(nvidia_draws_the_screen(&cards), None);
    }

    fn card(vendor: u16, connected: bool, node: Option<&str>) -> DrmCard {
        DrmCard {
            vendor,
            connected,
            render_node: node.map(str::to_owned),
        }
    }

    const NODE: &str = "/dev/dri/renderD129";

    #[test]
    fn gpu_choice_nvidia_alone() {
        let cards = [card(NVIDIA, true, Some(NODE))];
        assert_eq!(nvidia_draws_the_screen(&cards), Some(NODE));
    }

    #[test]
    fn gpu_choice_an_idle_igpu_beside_it_does_not_matter() {
        let cards = [
            card(INTEL, false, Some("/dev/dri/renderD128")),
            card(NVIDIA, true, Some(NODE)),
        ];
        assert_eq!(nvidia_draws_the_screen(&cards), Some(NODE));
    }

    #[test]
    fn gpu_choice_intel_or_amd_with_a_display_keeps_todays_order() {
        for other in [INTEL, AMD] {
            let both = [card(other, true, None), card(NVIDIA, true, Some(NODE))];
            assert_eq!(nvidia_draws_the_screen(&both), None);
        }
        let hybrid = [
            card(INTEL, true, Some("/dev/dri/renderD128")),
            card(NVIDIA, false, Some(NODE)),
        ];
        assert_eq!(nvidia_draws_the_screen(&hybrid), None);
    }

    #[test]
    fn gpu_choice_needs_a_render_node() {
        let cards = [card(NVIDIA, true, None)];
        assert_eq!(nvidia_draws_the_screen(&cards), None);
    }

    #[test]
    fn gpu_choice_ignores_an_unknown_card() {
        let cards = [card(0x1234, true, None), card(NVIDIA, true, Some(NODE))];
        assert_eq!(nvidia_draws_the_screen(&cards), Some(NODE));
    }

    #[test]
    fn gpu_choice_no_cards() {
        assert_eq!(nvidia_draws_the_screen(&[]), None);
    }

    #[test]
    fn gpu_choice_watching_decodes_where_the_screen_is_drawn() {
        const INTEL_NODE: &str = "/dev/dri/renderD128";
        const AMD_NODE: &str = "/dev/dri/renderD129";
        let hybrid = [
            card(INTEL, true, Some(INTEL_NODE)),
            card(NVIDIA, false, Some(NODE)),
        ];
        assert_eq!(intel_or_amd_drawing(&hybrid), Some(INTEL_NODE));
        let nvidia_alone = [
            card(INTEL, false, Some(INTEL_NODE)),
            card(NVIDIA, true, Some(NODE)),
        ];
        assert_eq!(intel_or_amd_drawing(&nvidia_alone), None);
        let amd_has_the_display = [
            card(INTEL, false, Some(INTEL_NODE)),
            card(AMD, true, Some(AMD_NODE)),
        ];
        assert_eq!(intel_or_amd_drawing(&amd_has_the_display), Some(AMD_NODE));
        // A display port the kernel does not report connected still decodes.
        assert_eq!(
            intel_or_amd_drawing(&[card(AMD, false, Some(AMD_NODE))]),
            Some(AMD_NODE)
        );
        assert_eq!(intel_or_amd_drawing(&[card(INTEL, true, None)]), None);
        assert_eq!(intel_or_amd_drawing(&[]), None);
    }

    #[test]
    fn gpu_choice_watching_decodes_on_nvidia_only_when_it_draws_alone() {
        const INTEL_NODE: &str = "/dev/dri/renderD128";
        let nvidia_alone = [
            card(INTEL, false, Some(INTEL_NODE)),
            card(NVIDIA, true, Some(NODE)),
        ];
        assert_eq!(watch_decoder(&nvidia_alone), Some(WatchDecoder::Cuda(NODE)));
        let hybrid = [
            card(INTEL, true, Some(INTEL_NODE)),
            card(NVIDIA, false, Some(NODE)),
        ];
        assert_eq!(
            watch_decoder(&hybrid),
            Some(WatchDecoder::Vaapi(INTEL_NODE))
        );
        // Both with a display: the picture is Intel's to draw, as for sharing.
        let both = [
            card(INTEL, true, Some(INTEL_NODE)),
            card(NVIDIA, true, Some(NODE)),
        ];
        assert_eq!(watch_decoder(&both), Some(WatchDecoder::Vaapi(INTEL_NODE)));
        assert_eq!(watch_decoder(&[card(NVIDIA, true, None)]), None);
        assert_eq!(watch_decoder(&[]), None);
    }

    #[test]
    fn vaapi_tries_the_card_with_the_display_first() {
        let nodes = || {
            ["renderD128", "renderD129", "renderD130"]
                .map(|name| PathBuf::from(format!("/dev/dri/{name}")))
                .to_vec()
        };
        let tree = SysTree::new("vaapi");
        tree.card("card0", "0x8086\n", "renderD128");
        tree.connector("card0-HDMI-A-1", "disconnected\n");
        tree.card("card1", "0x1002\n", "renderD129");
        tree.connector("card1-DP-1", "connected\n");
        let cards = read_cards_under(&tree.0);
        let mut order = nodes();
        vaapi_order(&mut order, &cards);
        let n = nodes();
        assert_eq!(order, [n[1].clone(), n[0].clone(), n[2].clone()]);

        // No display on either: the order stays.
        let idle = [
            card(INTEL, false, Some("/dev/dri/renderD128")),
            card(AMD, false, Some("/dev/dri/renderD129")),
        ];
        let mut order = nodes();
        vaapi_order(&mut order, &idle);
        assert_eq!(order, nodes());

        // Both with one: the lower node stays first.
        let both = [
            card(AMD, true, Some("/dev/dri/renderD129")),
            card(INTEL, true, Some("/dev/dri/renderD128")),
        ];
        let mut order = nodes();
        vaapi_order(&mut order, &both);
        assert_eq!(order, nodes());

        // NVIDIA's display is not VAAPI's to follow.
        let nvidia = [
            card(INTEL, false, Some("/dev/dri/renderD128")),
            card(NVIDIA, true, Some("/dev/dri/renderD130")),
        ];
        let mut order = nodes();
        vaapi_order(&mut order, &nvidia);
        assert_eq!(order, nodes());
    }

    #[test]
    fn gpu_choice_takes_the_card_with_the_display() {
        let cards = [
            card(NVIDIA, false, Some("/dev/dri/renderD128")),
            card(NVIDIA, true, Some(NODE)),
        ];
        assert_eq!(nvidia_draws_the_screen(&cards), Some(NODE));
    }
}

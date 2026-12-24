//! Anki's backend as its own apps call it: by number, with messages in and
//! out. The numbers belong to the version in Cargo.toml;
//! tests/test_kindle_engine.py compares them with the `anki` package.

use std::ops::Deref;

use anki::backend::{init_backend, Backend};
use anki_proto::backend::backend_error::Kind;
use anki_proto::backend::{BackendError, BackendInit};
use anki_proto::{card_rendering, cards, collection, decks, generic, notetypes, scheduler};
use prost::Message;

use crate::fail::{Fail, Res};

pub struct Anki(Backend);

impl Deref for Anki {
    type Target = Backend;
    fn deref(&self) -> &Backend {
        &self.0
    }
}

impl From<BackendError> for Fail {
    fn from(error: BackendError) -> Fail {
        match error.kind() {
            Kind::NotFoundError => Fail::new(404, "not_found", error.message),
            Kind::TemplateParse => Fail::new(500, "template", error.message),
            _ => Fail::new(500, "failed", error.message),
        }
    }
}

impl Anki {
    pub fn new() -> Res<Anki> {
        let init = BackendInit { preferred_langs: vec!["en".into()], locale_folder_path: String::new(), server: false };
        init_backend(&init.encode_to_vec()).map(Anki).map_err(|error| Fail::new(500, "failed", error))
    }

    fn call<I: Message, O: Message + Default>(&self, service: u32, method: u32, input: I) -> Res<O> {
        match self.0.run_service_method(service, method, &input.encode_to_vec()) {
            Ok(output) => O::decode(&output[..]).map_err(|error| Fail::new(500, "failed", error.to_string())),
            Err(error) => Err(BackendError::decode(&error[..]).unwrap_or_default().into()),
        }
    }
}

macro_rules! calls {
    ($($name:ident $service:literal $method:literal $input:ty => $output:ty;)*) => {
        impl Anki {
            $(pub fn $name(&self, input: $input) -> Res<$output> { self.call($service, $method, input) })*
        }
    };
}

calls! {
    add_custom_undo_entry 3 10 generic::String => generic::UInt32;
    merge_undo_entries 3 11 generic::UInt32 => collection::OpChanges;
    get_card 5 0 cards::CardId => cards::Card;
    update_cards 5 1 cards::UpdateCardsRequest => collection::OpChanges;
    deck_tree 7 4 decks::DeckTreeRequest => decks::DeckTreeNode;
    get_all_decks_legacy 7 6 generic::Empty => generic::Json;
    get_config_json 9 0 generic::String => generic::Json;
    all_deck_config_legacy 11 2 generic::Empty => generic::Json;
    answer_card 13 4 scheduler::CardAnswer => collection::OpChanges;
    sched_timing_today 13 5 generic::Empty => scheduler::SchedTimingTodayResponse;
    extend_limits 13 9 scheduler::ExtendLimitsRequest => generic::Empty;
    restore_buried_and_suspended_cards 13 12 cards::CardIds => collection::OpChanges;
    bury_or_suspend_cards 13 14 scheduler::BuryOrSuspendCardsRequest => collection::OpChangesWithCount;
    get_scheduling_states 13 23 cards::CardId => scheduler::SchedulingStates;
    compute_memory_state 13 37 cards::CardId => scheduler::ComputeMemoryStateResponse;
    get_notetype_legacy 23 7 notetypes::NotetypeId => generic::Json;
    extract_av_tags 27 3 card_rendering::ExtractAvTagsRequest => card_rendering::ExtractAvTagsResponse;
    render_existing_card 27 6 card_rendering::RenderExistingCardRequest => card_rendering::RenderCardResponse;
}

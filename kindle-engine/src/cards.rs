//! Cards as the Kindle shows them. The rules are those of the browser
//! converter and the phone app: their JavaScript runs here unchanged.

use std::cell::RefCell;
use std::collections::{BTreeSet, HashMap};
use std::rc::Rc;

use anki_proto::card_rendering::{rendered_template_node::Value as Node, ExtractAvTagsRequest, RenderExistingCardRequest};
use anki_proto::notetypes::NotetypeId;
use rquickjs::{CatchResultExt, Context, Function, Object, Runtime};
use serde_json::{json, Map, Value};

use crate::engine::Engine;
use crate::fail::{Fail, Res};
use crate::media::Picture;
use crate::whole::sha1_hex;

const CONVERT: &str = include_str!("../../plugin/kindleanki.koplugin/web/convert.js");
const CARDS: &str = include_str!("../../android/app/src/main/assets/cards.js");

/// Changes with the code that turns a note into a card.
pub fn code_version() -> String {
    sha1_hex(format!("{CONVERT}{CARDS}").as_bytes())
}

/// The cards as Anki renders them, and their note types.
pub struct Rendered {
    ids: Vec<i64>,
    input: Value,
}

pub fn render(engine: &Engine, ids: &[i64]) -> Res<Rendered> {
    let mut cards = vec![];
    let mut models = Map::new();
    let mut found = vec![];
    for id in ids {
        let rows = engine.query(
            "select c.ord, n.mid, n.flds from cards c join notes n on n.id = c.nid where c.id = ?", vec![json!(id)],
        )?;
        let Some(row) = rows.first() else { continue };
        let model = row[1].as_i64().unwrap_or(0).to_string();
        if !models.contains_key(&model) {
            let notetype = engine.backend.get_notetype_legacy(NotetypeId { ntid: row[1].as_i64().unwrap_or(0) })?;
            models.insert(model.clone(), serde_json::from_slice(&notetype.json)?);
        }
        let (question, answer) = sides(engine, *id)?;
        cards.push(json!({"ord": row[0], "model": model, "fields": row[2], "question": question, "answer": answer}));
        found.push(*id);
    }
    Ok(Rendered { ids: found, input: json!({"cards": cards, "models": models}) })
}

fn sides(engine: &Engine, id: i64) -> Res<(String, String)> {
    let request = RenderExistingCardRequest { card_id: id, browser: false, partial_render: false };
    let output = match engine.backend.render_existing_card(request) {
        Ok(output) => output,
        // A faulty template: Anki shows what is wrong instead of the card.
        Err(fail) if fail.code == "template" => return Ok((fail.message.clone(), fail.message)),
        Err(fail) => return Err(fail),
    };
    let side = |nodes: Vec<anki_proto::card_rendering::RenderedTemplateNode>, question_side: bool| -> Res<String> {
        let text = nodes.into_iter().map(|node| match node.value {
            Some(Node::Text(text)) => text,
            Some(Node::Replacement(part)) => part.current_text,
            None => String::new(),
        }).collect();
        Ok(engine.backend.extract_av_tags(ExtractAvTagsRequest { text, question_side })?.text)
    };
    Ok((side(output.question_nodes, true)?, side(output.answer_nodes, false)?))
}

/// Returns the cards in the protocol's shape. `look_up` finds a picture by
/// the name the card uses; the names it does not find are returned as well.
pub fn convert(rendered: &Rendered, pictures: &HashMap<String, Picture>) -> Res<(Vec<Value>, BTreeSet<String>)> {
    let runtime = Runtime::new()?;
    // Old Kindles have little memory; a card's text needs a small part of this.
    runtime.set_memory_limit(96 * 1024 * 1024);
    runtime.set_max_stack_size(1024 * 1024);
    let context = Context::full(&runtime)?;
    let absent = Rc::new(RefCell::new(BTreeSet::new()));
    let output: String = context.with(|js| -> Res<String> {
        let known: HashMap<String, String> = pictures.iter().map(|(name, picture)| {
            (name.clone(), json!({"name": picture.name, "width": picture.width, "height": picture.height}).to_string())
        }).collect();
        let missing = absent.clone();
        let look_up = Function::new(js.clone(), move |name: String| -> String {
            known.get(&name).cloned().unwrap_or_else(|| {
                missing.borrow_mut().insert(name);
                "null".into()
            })
        })?;
        let host = Object::new(js.clone())?;
        host.set("picture", look_up)?;
        host.set("input", rendered.input.to_string())?;
        js.globals().set("Host", host)?;
        for script in [CONVERT, CARDS] {
            js.eval::<(), _>(script).catch(&js).map_err(|error| Fail::new(500, "failed", error.to_string()))?;
        }
        js.eval::<String, _>(
            "(function () {
                var input = JSON.parse(Host.input), missed = [];
                var cards = KindleAnkiCards.convertCards(input.cards, input.models, function (name) {
                    return JSON.parse(Host.picture(name));
                }, missed);
                return JSON.stringify({ cards: cards, missed: missed });
            })()",
        ).catch(&js).map_err(|error| Fail::new(500, "failed", error.to_string()))
    })?;
    let output: Value = serde_json::from_str(&output)?;
    let mut result = vec![];
    for (index, id) in rendered.ids.iter().enumerate() {
        let mut item = match &output["cards"][index] {
            Value::Object(fields) => fields.clone(),
            other => Map::from_iter([("skip".to_string(), other.clone())]),
        };
        item.insert("id".into(), json!(id.to_string()));
        if output["missed"][index] == json!(true) {
            item.insert("images_missing".into(), json!(true));
        }
        result.push(Value::Object(item));
    }
    let absent = absent.borrow().clone();
    Ok((result, absent))
}

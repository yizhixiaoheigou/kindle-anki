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

/// The conversion's JavaScript. Loading it takes a Kindle a while, so one
/// serves a whole request.
struct Converter {
    context: Context,
    pictures: Rc<RefCell<HashMap<String, Picture>>>,
    /// Names that were looked up and not found.
    absent: Rc<RefCell<BTreeSet<String>>>,
}

impl Converter {
    fn new() -> Res<Converter> {
        let runtime = Runtime::new()?;
        // Old Kindles have little memory; a card's text needs a small part of this.
        runtime.set_memory_limit(96 * 1024 * 1024);
        runtime.set_max_stack_size(1024 * 1024);
        let converter = Converter { context: Context::full(&runtime)?, pictures: Rc::default(), absent: Rc::default() };
        let (pictures, absent) = (converter.pictures.clone(), converter.absent.clone());
        converter.context.with(|js| -> Res<()> {
            let look_up = Function::new(js.clone(), move |name: String| -> String {
                match pictures.borrow().get(&name) {
                    Some(picture) => {
                        json!({"name": picture.name, "width": picture.width, "height": picture.height}).to_string()
                    }
                    None => {
                        absent.borrow_mut().insert(name);
                        "null".into()
                    }
                }
            })?;
            let host = Object::new(js.clone())?;
            host.set("picture", look_up)?;
            js.globals().set("Host", host)?;
            for script in [CONVERT, CARDS] {
                js.eval::<(), _>(script).catch(&js).map_err(|error| Fail::new(500, "failed", error.to_string()))?;
            }
            Ok(())
        })?;
        Ok(converter)
    }

    /// For each card what it becomes, and whether a picture was missing.
    fn run(&self, cards: Vec<&Value>, models: &Value) -> Res<Vec<(Value, bool)>> {
        let output: String = self.context.with(|js| -> Res<String> {
            js.globals().get::<_, Object>("Host")?.set("input", json!({"cards": cards, "models": models}).to_string())?;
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
        let mut output: Value = serde_json::from_str(&output)?;
        Ok((0..cards.len()).map(|index| (output["cards"][index].take(), output["missed"][index] == json!(true))).collect())
    }
}

/// Returns the cards in the protocol's shape. `find` gets the names of the
/// pictures the cards show and returns those it has. Most cards show none, and
/// only the others are converted once more, with the sizes of their pictures.
pub fn convert(
    rendered: &Rendered, find: impl FnOnce(Vec<String>) -> Res<HashMap<String, Picture>>,
) -> Res<Vec<Value>> {
    let converter = Converter::new()?;
    let cards: Vec<&Value> = rendered.input["cards"].as_array().map(|cards| cards.iter().collect()).unwrap_or_default();
    let models = &rendered.input["models"];
    let mut converted = converter.run(cards.clone(), models)?;
    let names: Vec<String> = converter.absent.take().into_iter().collect();
    if !names.is_empty() {
        converter.pictures.replace(find(names)?);
        let again: Vec<usize> = (0..cards.len()).filter(|index| converted[*index].1).collect();
        let second = converter.run(again.iter().map(|index| cards[*index]).collect(), models)?;
        for (index, result) in again.into_iter().zip(second) {
            converted[index] = result;
        }
        let absent = converter.absent.borrow().len();
        if absent > 0 {
            eprintln!("{absent} pictures are not on the server");
        }
    }
    Ok(rendered.ids.iter().zip(converted).map(|(id, (card, missed))| {
        let mut item = match card {
            Value::Object(fields) => fields,
            other => Map::from_iter([("skip".to_string(), other)]),
        };
        item.insert("id".into(), json!(id.to_string()));
        if missed {
            item.insert("images_missing".into(), json!(true));
        }
        Value::Object(item)
    }).collect())
}

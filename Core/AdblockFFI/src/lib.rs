use adblock::FilterSet;
use adblock::content_blocking::{CbResourceType, CbRule, CbType, ignore_previous_fp_documents};
use serde_json::{Value, json};
use std::ffi::{CString, c_char};
use std::{panic, slice, str};

#[repr(C)]
#[derive(Default)]
pub struct XenonRules {
    blocks: *mut c_char,
    exceptions: *mut c_char,
    hides: *mut c_char,
    skipped: usize,
}

// WebKit now distinguishes fetch, ping and websocket loads, and can scope a
// document rule to child frames without exempting first-party frames.
const SUBRESOURCES: [&str; 10] = [
    "image",
    "style-sheet",
    "script",
    "font",
    "media",
    "svg-document",
    "ping",
    "fetch",
    "websocket",
    "other",
];

fn webkit_rule(mut rule: CbRule, source: &str, excluded: &[&str]) -> Option<Value> {
    let trigger = &mut rule.trigger;
    if rule.action.typ == CbType::CssDisplayNone {
        // A bare domain in a WebKit cosmetic trigger misses its subdomains.
        for name in trigger
            .if_domain
            .iter_mut()
            .chain(&mut trigger.unless_domain)
            .flatten()
        {
            if !name.starts_with('*') {
                name.insert(0, '*');
            }
        }
    } else {
        // Brave escapes internal separators as literal carets and drops the
        // final one. A path can also end where the last separator would match.
        const SEPARATOR: &str = "[^a-zA-Z0-9_.%-]";
        let pattern = source.trim_start_matches("@@").split('$').next()?;
        let url = &mut trigger.url_filter;
        *url = url.replacen(r"^[^:]+:(//)?", "^[a-z-]+://", 1);
        if url.contains(r"\^") {
            *url = url.replace(r"\^", SEPARATOR);
        }
        if pattern.ends_with('^') {
            if pattern.starts_with("||") && !pattern.contains('/') {
                url.push_str(SEPARATOR);
            } else {
                url.push_str(&format!("({SEPARATOR}.*)?$"));
            }
        }
    }
    let mut value = serde_json::to_value(&rule).ok()?;
    if !excluded.is_empty() {
        value["trigger"]["resource-type"] = json!(
            SUBRESOURCES
                .iter()
                .filter(|kind| !excluded.contains(kind))
                .collect::<Vec<_>>()
        );
    } else if let Some(types) = value["trigger"]
        .get_mut("resource-type")
        .and_then(Value::as_array_mut)
    {
        for kind in types.iter_mut() {
            if kind == "raw" {
                *kind = json!("fetch");
            }
        }
        types.sort_unstable_by(|a, b| a.as_str().cmp(&b.as_str()));
        if types.len() == 1 && types[0] == "document" {
            value["trigger"]["load-context"] = json!(["child-frame"]);
        }
    } else if rule.action.typ == CbType::Block {
        value["trigger"]["resource-type"] = json!(SUBRESOURCES);
    }
    Some(value)
}

fn write_rule(buffer: &mut Vec<u8>, rule: CbRule, source: &str, excluded: &[&str]) -> Option<()> {
    serde_json::to_writer(&mut *buffer, &webkit_rule(rule, source, excluded)?).ok()?;
    buffer.push(b'\n');
    Some(())
}

// Only expand a pure exclusion. With an explicit positive type, Brave's
// selection is authoritative (e.g. image,~script must stay image-only).
fn excluded_resources(source: &str) -> Vec<&str> {
    let mut excluded = Vec::new();
    if let Some((_, options)) = source.split_once('$') {
        for option in options.split(',') {
            if option.contains('=')
                || matches!(
                    option.trim_start_matches('~'),
                    "1p" | "3p" | "first-party" | "third-party" | "match-case" | "important"
                )
            {
                continue;
            }
            match option.strip_prefix('~') {
                Some(kind) if SUBRESOURCES.contains(&kind) => excluded.push(kind),
                _ => return Vec::new(),
            }
        }
    }
    excluded
}

fn convert(text: &str) -> Option<XenonRules> {
    let mut skipped = text.lines().count();
    let (mut blocks, mut exceptions, mut hides) = (Vec::new(), Vec::new(), Vec::new());
    let guard = ignore_previous_fp_documents();
    // badfilter cancels another line. Let Brave resolve those pairs together
    // before associating each remaining source with its individual output.
    let active;
    let lines = if text.contains("badfilter") {
        let mut set = FilterSet::new(true);
        set.add_filter_list(text.to_owned(), Default::default());
        active = set.into_content_blocking().ok()?.1.join("\n");
        active.lines()
    } else {
        text.lines()
    };
    for line in lines {
        // Do not turn unhide rules into extra hides or procedural syntax into CSS.
        if line.len() < 3 || !line.is_ascii() || line.contains("#@#") || line.contains("#?#") {
            continue;
        }
        // The bulk API moves exceptions to the end and may emit two rules
        // per filter, so its list of sources cannot be zipped with the output.
        let mut set = FilterSet::new(true);
        set.add_filter_list(line.to_owned(), Default::default());
        let (mut rules, used) = set.into_content_blocking().ok()?;
        if rules.last() == Some(&guard) {
            rules.pop();
        }
        let Some(source) = used.first() else { continue };
        // WebKit has no empty resource type or entity-domain wildcard.
        if rules.iter().any(|r| {
            let t = &r.trigger;
            t.resource_type
                .as_ref()
                .is_some_and(|types| types.is_empty())
                || t.if_domain
                    .iter()
                    .chain(&t.unless_domain)
                    .flatten()
                    .any(|name| name.ends_with(".*"))
        }) {
            continue;
        }

        let excluded = excluded_resources(source);
        if !excluded.is_empty() {
            // A negative-only list covers subresources. Discard the additional
            // document trigger Brave uses to approximate frame handling.
            rules.truncate(1);
        }
        for mut rule in rules {
            let buffer = match rule.action.typ {
                CbType::IgnorePreviousRules => &mut exceptions,
                CbType::CssDisplayNone => &mut hides,
                _ => &mut blocks,
            };
            // A party-specific mixed rule needs separate frame scoping.
            if let Some(types) = &mut rule.trigger.resource_type
                && types.len() > 1
                && types.remove(&CbResourceType::Document)
                && excluded.is_empty()
            {
                let mut frame = rule.clone();
                frame.trigger.resource_type = Some([CbResourceType::Document].into());
                write_rule(buffer, frame, source, &[])?;
            }
            write_rule(buffer, rule, source, &excluded)?;
        }
        skipped -= 1;
    }
    let [blocks, exceptions, hides] =
        [blocks, exceptions, hides].map(|bytes| CString::new(bytes).unwrap());
    Some(XenonRules {
        blocks: blocks.into_raw(),
        exceptions: exceptions.into_raw(),
        hides: hides.into_raw(),
        skipped,
    })
}

/// # Safety
/// The input must remain readable for `length` bytes through this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xenon_convert_filters(text: *const u8, length: usize) -> XenonRules {
    if text.is_null() {
        return XenonRules::default();
    }
    // A malformed downloaded list must never unwind through Swift.
    panic::catch_unwind(|| {
        let bytes = unsafe { slice::from_raw_parts(text, length) };
        convert(str::from_utf8(bytes).ok()?)
    })
    .ok()
    .flatten()
    .unwrap_or_default()
}

/// # Safety
/// Pass the unmodified result of xenon_convert_filters exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xenon_free_rules(rules: XenonRules) {
    for ptr in [rules.blocks, rules.exceptions, rules.hides] {
        if !ptr.is_null() {
            drop(unsafe { CString::from_raw(ptr) });
        }
    }
}

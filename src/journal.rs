use super::*;
use std::collections::HashMap;

pub fn overview(db: &Connection, p: &V) -> Result<V> {
    let day = p["day"].as_str().ok_or("Missing day")?;
    let mut stmt = db.prepare(
        "SELECT stamp,body FROM notes WHERE stamp>=?1 AND stamp<=?2 ORDER BY stamp DESC",
    )?;
    let mut rows = stmt.query(params![day, format!("{day}~")])?;
    let token = regex::Regex::new(r"[\p{L}\p{N}]+(?:['’][\p{L}]+)*")?;
    let idea = regex::Regex::new(
        r"\b(idea|what if|we could|we should|let['’]s try|how about|maybe we)\b",
    )?;
    let action = regex::Regex::new(
        r"\b(i need to|we need to|i['’]ll|i will|remember to|don['’]t forget|remind me|follow up|to do|i have to)\b",
    )?;
    let mut counts = HashMap::new();
    let mut hours = HashMap::new();
    let (mut ideas, mut tasks) = (vec![], vec![]);
    let (mut total, mut segments) = (0, 0);
    while let Some(r) = rows.next()? {
        let stamp: String = r.get(0)?;
        let text: String = r.get(1)?;
        let lower = text.to_lowercase();
        let snippet = || {
            format!(
                "{}   {}",
                stamp.get(11..16).unwrap_or(""),
                text.trim().chars().take(150).collect::<String>()
            )
        };
        if ideas.len() < 5 && idea.is_match(&lower) {
            ideas.push(snippet())
        }
        if tasks.len() < 5 && action.is_match(&lower) {
            tasks.push(snippet())
        }
        segments += 1;
        for m in token.find_iter(&lower) {
            *counts.entry(m.as_str().to_owned()).or_insert(0usize) += 1;
            *hours
                .entry(stamp.get(11..13).unwrap_or("00").to_owned())
                .or_insert(0usize) += 1;
            total += 1;
        }
    }
    let mut words: Vec<_> = counts.into_iter().collect();
    words.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    let top = words
        .iter()
        .take(8)
        .map(|(w, n)| format!("{w} ×{n}"))
        .collect::<Vec<_>>()
        .join("   ·   ");
    let stop = "about after again also because before could doing don't going gonna gotta have here just know like maybe need really right should something that that's their them then there these they think this want were what when where which will with would yeah your you're";
    let topics = words
        .iter()
        .filter(|(w, n)| *n > 1 && w.len() > 3 && !stop.split_whitespace().any(|x| x == w))
        .take(6)
        .map(|x| x.0.as_str())
        .collect::<Vec<_>>()
        .join(" · ");
    let peak = hours
        .into_iter()
        .max_by_key(|x| x.1)
        .map(|x| format!("   ·   busiest hour {}:00", x.0))
        .unwrap_or_default();
    let mut lines = vec![format!("{total} words   ·   {segments} segments{peak}")];
    if total > 0 {
        lines.push(format!("Most spoken   {top}"));
        if !topics.is_empty() {
            lines.push(format!("Possible topics   {topics}"))
        }
        for (label, items) in [("Possible ideas", ideas), ("Possible actions", tasks)] {
            if !items.is_empty() {
                lines.push(format!("{label}\n{}", items.join("\n")))
            }
        }
    }
    Ok(json!({"lines":lines}))
}

pub fn context(db: &Connection, p: &V) -> Result<V> {
    let id = p["id"].as_i64().ok_or("Missing id")?;
    let mut stmt=db.prepare("SELECT rowid,stamp,body FROM notes WHERE stamp BETWEEN datetime((SELECT stamp FROM notes WHERE rowid=?1),'-2 minutes') AND datetime((SELECT stamp FROM notes WHERE rowid=?1),'+2 minutes') ORDER BY stamp,rowid")?;
    let lines = stmt
        .query_map([id], |r| {
            Ok(format!(
                "{}{}\n{}",
                if r.get::<_, i64>(0)? == id {
                    "▶ "
                } else {
                    ""
                },
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?
            ))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(json!({"text":lines.join("\n\n")}))
}

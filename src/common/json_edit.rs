//! Format-preserving JSON field edits for `rose pin` (docs/ARCHITECTURE.md 6.1).
//!
//! The document is parsed into spans, edited by splicing the original text, and
//! re-parsed after every change. Whitespace, key order, and the spelling of
//! every untouched value stay byte-identical - only the edited field changes.
//! Only object members are walked; arrays are validated and skipped.

#[derive(Debug, Clone)]
pub struct JsonDoc {
    text: String,
    root: Node,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Kind {
    Object,
    Array,
    String,
    Number,
    Bool,
    Null,
}

#[derive(Debug, Clone)]
struct Node {
    kind: Kind,
    start: usize,
    end: usize,
    members: Vec<Member>,
}

#[derive(Debug, Clone)]
struct Member {
    key: String,
    key_start: usize,
    value: Node,
}

impl Node {
    fn leaf(kind: Kind, start: usize, end: usize) -> Node {
        Node { kind, start, end, members: Vec::new() }
    }

    fn object(start: usize, end: usize, members: Vec<Member>) -> Node {
        Node { kind: Kind::Object, start, end, members }
    }
}

impl JsonDoc {
    /// Parses a JSON object. Errors carry a byte offset and are user-facing
    /// only through the caller's own message.
    pub fn parse(text: &str) -> Result<JsonDoc, String> {
        let mut p = Parser::new(text);
        p.skip_ws();
        let root = p.parse_value()?;
        p.skip_ws();
        if p.i != text.len() {
            return Err(format!("trailing data at byte {}", p.i));
        }
        if root.kind != Kind::Object {
            return Err("the document root is not a JSON object".to_string());
        }
        Ok(JsonDoc { text: text.to_string(), root })
    }

    pub fn text(&self) -> &str {
        &self.text
    }

    /// Decoded value when the field is a JSON string.
    pub fn string_value(&self, path: &[&str]) -> Option<String> {
        let node = Self::find(&self.root, path)?;
        if node.kind != Kind::String {
            return None;
        }
        serde_json::from_str::<String>(&self.text[node.start..node.end]).ok()
    }

    pub fn has(&self, path: &[&str]) -> bool {
        Self::find(&self.root, path).is_some()
    }

    pub fn is_empty_object(&self, path: &[&str]) -> bool {
        match Self::find(&self.root, path) {
            Some(n) => n.kind == Kind::Object && n.members.is_empty(),
            None => false,
        }
    }

    /// Sets a string field, creating missing parent objects. Returns the old
    /// string when the field already existed.
    pub fn set_string(&mut self, path: &[&str], value: &str) -> Result<Option<String>, String> {
        if path.is_empty() {
            return Err("empty JSON path".to_string());
        }
        loop {
            if let Some(node) = Self::find(&self.root, path) {
                let old = if node.kind == Kind::String {
                    serde_json::from_str::<String>(&self.text[node.start..node.end]).ok()
                } else {
                    None
                };
                let quoted = quote(value);
                self.text.replace_range(node.start..node.end, &quoted);
                self.reparse()?;
                return Ok(old);
            }

            // Deepest existing parent; missing intermediate objects are added
            // one level at a time so each insertion keeps the local style.
            let mut split = path.len() - 1;
            while split > 0 && Self::find(&self.root, &path[..split]).is_none() {
                split -= 1;
            }
            let parent = Self::find(&self.root, &path[..split])
                .ok_or_else(|| "parent path is missing".to_string())?;
            if parent.kind != Kind::Object {
                return Err(format!("`{}` is not an object", path[..split].join(".")));
            }
            let key = path[split];
            let leaf = split + 1 == path.len();
            let value_text = if leaf {
                quote(value)
            } else {
                "{}".to_string()
            };
            let start = parent.start;
            let end = parent.end;
            let members = parent.members.clone();
            self.insert_member(start, end, &members, key, &value_text)?;
            self.reparse()?;
            if leaf {
                return Ok(None);
            }
        }
    }

    /// Removes a member. Returns its old string value when it was a string.
    pub fn remove(&mut self, path: &[&str]) -> Result<Option<String>, String> {
        if path.is_empty() {
            return Err("empty JSON path".to_string());
        }
        let Some((parent, index)) = Self::find_parent(&self.root, path) else {
            return Ok(None);
        };
        let old = if parent.members[index].value.kind == Kind::String {
            serde_json::from_str::<String>(
                &self.text[parent.members[index].value.start..parent.members[index].value.end],
            )
            .ok()
        } else {
            None
        };
        let start = parent.start;
        let end = parent.end;
        let members = parent.members.clone();
        self.remove_member(start, end, &members, index)?;
        self.reparse()?;
        Ok(old)
    }

    fn reparse(&mut self) -> Result<(), String> {
        let doc = JsonDoc::parse(&self.text)?;
        self.root = doc.root;
        Ok(())
    }

    fn find<'a>(node: &'a Node, path: &[&str]) -> Option<&'a Node> {
        let Some((head, rest)) = path.split_first() else {
            return Some(node);
        };
        if node.kind != Kind::Object {
            return None;
        }
        let member = node.members.iter().find(|m| m.key == *head)?;
        Self::find(&member.value, rest)
    }

    fn find_parent<'a>(node: &'a Node, path: &[&str]) -> Option<(&'a Node, usize)> {
        let (head, rest) = path.split_first()?;
        if node.kind != Kind::Object {
            return None;
        }
        let index = node.members.iter().position(|m| m.key == *head)?;
        if rest.is_empty() {
            Some((node, index))
        } else {
            Self::find_parent(&node.members[index].value, rest)
        }
    }

    fn eol(&self) -> &'static str {
        if self.text.contains("\r\n") {
            "\r\n"
        } else {
            "\n"
        }
    }

    /// Leading spaces/tabs of the line containing `pos`.
    fn line_leading_ws(&self, pos: usize) -> String {
        let line_start = self.text[..pos].rfind('\n').map(|i| i + 1).unwrap_or(0);
        self.text[line_start..]
            .chars()
            .take_while(|c| *c == ' ' || *c == '\t')
            .collect()
    }

    fn line_start_if_ws_before(&self, pos: usize) -> usize {
        let line_start = self.text[..pos].rfind('\n').map(|i| i + 1).unwrap_or(0);
        if self.text[line_start..pos]
            .chars()
            .all(|c| c == ' ' || c == '\t' || c == '\r')
        {
            line_start
        } else {
            pos
        }
    }

    fn insert_member(
        &mut self,
        start: usize,
        end: usize,
        members: &[Member],
        key: &str,
        value: &str,
    ) -> Result<(), String> {
        let quoted_key = quote(key);
        let multiline = self.text.contains('\n');
        let nl = self.eol();
        if members.is_empty() {
            if multiline {
                let member_indent = format!("{}  ", self.line_leading_ws(start));
                let closing_indent = self.line_leading_ws(start);
                let body =
                    format!("{nl}{member_indent}{quoted_key}: {value}{nl}{closing_indent}");
                self.text.replace_range(start + 1..end - 1, &body);
            } else {
                let body = format!("{quoted_key}:{value}");
                self.text.replace_range(start + 1..end - 1, &body);
            }
        } else {
            let last = members.last().ok_or_else(|| "missing last member".to_string())?;
            let at = last.value.end;
            if multiline {
                let indent = self.line_leading_ws(last.key_start);
                let body = format!(",{nl}{indent}{quoted_key}: {value}");
                self.text.insert_str(at, &body);
            } else {
                let body = format!(",{quoted_key}:{value}");
                self.text.insert_str(at, &body);
            }
        }
        Ok(())
    }

    fn remove_member(
        &mut self,
        start: usize,
        end: usize,
        members: &[Member],
        index: usize,
    ) -> Result<(), String> {
        if members.len() == 1 {
            self.text.replace_range(start + 1..end - 1, "");
            return Ok(());
        }
        let member = &members[index];
        if index + 1 < members.len() {
            let from = self.line_start_if_ws_before(member.key_start);
            let to = self.line_start_if_ws_before(members[index + 1].key_start);
            self.text.replace_range(from..to, "");
        } else {
            let from = members[index - 1].value.end;
            let to = member.value.end;
            self.text.replace_range(from..to, "");
        }
        Ok(())
    }
}

struct Parser<'a> {
    text: &'a str,
    bytes: &'a [u8],
    i: usize,
}

impl<'a> Parser<'a> {
    fn new(text: &'a str) -> Parser<'a> {
        Parser { text, bytes: text.as_bytes(), i: 0 }
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.i).copied()
    }

    fn bump(&mut self) {
        self.i += 1;
    }

    fn skip_ws(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.bump();
        }
    }

    fn err<T>(&self, msg: &str) -> Result<T, String> {
        Err(format!("{msg} at byte {}", self.i))
    }

    fn parse_value(&mut self) -> Result<Node, String> {
        self.skip_ws();
        match self.peek() {
            Some(b'{') => self.parse_object(),
            Some(b'[') => self.parse_array(),
            Some(b'"') => self.parse_string_node(),
            Some(b't') => self.parse_literal("true", Kind::Bool),
            Some(b'f') => self.parse_literal("false", Kind::Bool),
            Some(b'n') => self.parse_literal("null", Kind::Null),
            Some(b'-' | b'0'..=b'9') => self.parse_number(),
            _ => self.err("expected a JSON value"),
        }
    }

    fn parse_object(&mut self) -> Result<Node, String> {
        let start = self.i;
        self.bump(); // {
        let mut members = Vec::new();
        let mut after_comma = false;
        loop {
            self.skip_ws();
            if self.peek() == Some(b'}') {
                if after_comma {
                    return self.err("trailing comma");
                }
                self.bump();
                return Ok(Node::object(start, self.i, members));
            }
            after_comma = false;
            let (key, key_start) = self.parse_key()?;
            self.skip_ws();
            if self.peek() != Some(b':') {
                return self.err("expected `:`");
            }
            self.bump();
            let value = self.parse_value()?;
            members.push(Member { key, key_start, value });
            self.skip_ws();
            match self.peek() {
                Some(b',') => {
                    self.bump();
                    after_comma = true;
                }
                Some(b'}') => {
                    self.bump();
                    return Ok(Node::object(start, self.i, members));
                }
                _ => return self.err("expected `,` or `}`"),
            }
        }
    }

    fn parse_array(&mut self) -> Result<Node, String> {
        let start = self.i;
        self.bump(); // [
        let mut after_comma = false;
        loop {
            self.skip_ws();
            if self.peek() == Some(b']') {
                if after_comma {
                    return self.err("trailing comma");
                }
                self.bump();
                return Ok(Node::leaf(Kind::Array, start, self.i));
            }
            after_comma = false;
            self.parse_value()?;
            self.skip_ws();
            match self.peek() {
                Some(b',') => {
                    self.bump();
                    after_comma = true;
                }
                Some(b']') => {
                    self.bump();
                    return Ok(Node::leaf(Kind::Array, start, self.i));
                }
                _ => return self.err("expected `,` or `]`"),
            }
        }
    }

    fn parse_key(&mut self) -> Result<(String, usize), String> {
        let start = self.i;
        self.scan_string()?;
        let end = self.i;
        let key = serde_json::from_str::<String>(&self.text[start..end])
            .map_err(|e| format!("invalid key at byte {start}: {e}"))?;
        Ok((key, start))
    }

    fn parse_string_node(&mut self) -> Result<Node, String> {
        let start = self.i;
        self.scan_string()?;
        Ok(Node::leaf(Kind::String, start, self.i))
    }

    fn scan_string(&mut self) -> Result<(), String> {
        if self.peek() != Some(b'"') {
            return self.err("expected a string");
        }
        self.bump();
        loop {
            match self.peek() {
                None => return self.err("unterminated string"),
                Some(b'"') => {
                    self.bump();
                    return Ok(());
                }
                Some(b'\\') => {
                    self.bump();
                    match self.peek() {
                        Some(b'"' | b'\\' | b'/' | b'b' | b'f' | b'n' | b'r' | b't') => {
                            self.bump();
                        }
                        Some(b'u') => {
                            self.bump();
                            for _ in 0..4 {
                                if !self
                                    .peek()
                                    .map(|b| b.is_ascii_hexdigit())
                                    .unwrap_or(false)
                                {
                                    return self.err("invalid `\\u` escape");
                                }
                                self.bump();
                            }
                        }
                        _ => return self.err("invalid escape"),
                    }
                }
                Some(b) if b < 0x20 => return self.err("control character in string"),
                Some(b) if b < 0x80 => self.bump(),
                Some(_) => {
                    let ch = self.text[self.i..].chars().next().unwrap();
                    self.i += ch.len_utf8();
                }
            }
        }
    }

    fn parse_number(&mut self) -> Result<Node, String> {
        let start = self.i;
        if self.peek() == Some(b'-') {
            self.bump();
        }
        match self.peek() {
            Some(b'0') => self.bump(),
            Some(b'1'..=b'9') => {
                self.bump();
                while matches!(self.peek(), Some(b'0'..=b'9')) {
                    self.bump();
                }
            }
            _ => return self.err("invalid number"),
        }
        if self.peek() == Some(b'.') {
            self.bump();
            if !matches!(self.peek(), Some(b'0'..=b'9')) {
                return self.err("invalid fraction");
            }
            while matches!(self.peek(), Some(b'0'..=b'9')) {
                self.bump();
            }
        }
        if matches!(self.peek(), Some(b'e' | b'E')) {
            self.bump();
            if matches!(self.peek(), Some(b'+' | b'-')) {
                self.bump();
            }
            if !matches!(self.peek(), Some(b'0'..=b'9')) {
                return self.err("invalid exponent");
            }
            while matches!(self.peek(), Some(b'0'..=b'9')) {
                self.bump();
            }
        }
        Ok(Node::leaf(Kind::Number, start, self.i))
    }

    fn parse_literal(&mut self, word: &str, kind: Kind) -> Result<Node, String> {
        let start = self.i;
        if self.text[self.i..].starts_with(word) {
            self.i += word.len();
            Ok(Node::leaf(kind, start, self.i))
        } else {
            self.err("invalid literal")
        }
    }
}

/// Quotes and escapes a string for JSON output.
fn quote(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c < ' ' => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replaces_nested_value_and_preserves_formatting() {
        let src = "{\n  \"name\": \"app\",\n  \"engines\": {\n    \"node\": \">=18\"\n  },\n  \"private\": true\n}\n";
        let mut doc = JsonDoc::parse(src).unwrap();
        let old = doc.set_string(&["engines", "node"], "20.11.1").unwrap();
        assert_eq!(old.as_deref(), Some(">=18"));
        assert_eq!(
            doc.text(),
            "{\n  \"name\": \"app\",\n  \"engines\": {\n    \"node\": \"20.11.1\"\n  },\n  \"private\": true\n}\n"
        );
    }

    #[test]
    fn creates_missing_parent_objects_in_local_style() {
        let src = "{\n  \"name\": \"app\"\n}\n";
        let mut doc = JsonDoc::parse(src).unwrap();
        doc.set_string(&["engines", "node"], "20.11.1").unwrap();
        assert_eq!(
            doc.text(),
            "{\n  \"name\": \"app\",\n  \"engines\": {\n    \"node\": \"20.11.1\"\n  }\n}\n"
        );
    }

    #[test]
    fn inserts_into_empty_and_one_line_objects() {
        let mut doc = JsonDoc::parse("{\n  \"engines\": {}\n}\n").unwrap();
        doc.set_string(&["engines", "node"], "20.11.1").unwrap();
        assert_eq!(
            doc.text(),
            "{\n  \"engines\": {\n    \"node\": \"20.11.1\"\n  }\n}\n"
        );

        let mut doc = JsonDoc::parse("{\"engines\":{}}").unwrap();
        doc.set_string(&["engines", "node"], "20.11.1").unwrap();
        assert_eq!(doc.text(), "{\"engines\":{\"node\":\"20.11.1\"}}");
    }

    #[test]
    fn removes_members_and_prunes_empty_parents() {
        let src = "{\n  \"name\": \"app\",\n  \"engines\": {\n    \"node\": \"20.11.1\"\n  }\n}\n";
        let mut doc = JsonDoc::parse(src).unwrap();
        assert_eq!(
            doc.remove(&["engines", "node"]).unwrap().as_deref(),
            Some("20.11.1")
        );
        assert_eq!(
            doc.text(),
            "{\n  \"name\": \"app\",\n  \"engines\": {}\n}\n"
        );
        assert!(doc.is_empty_object(&["engines"]));
        doc.remove(&["engines"]).unwrap();
        assert_eq!(doc.text(), "{\n  \"name\": \"app\"\n}\n");
    }

    #[test]
    fn handles_crlf_and_escaped_values() {
        let src = "{\r\n  \"engines\": {\r\n    \"node\": \">=18\"\r\n  }\r\n}\r\n";
        let mut doc = JsonDoc::parse(src).unwrap();
        doc.set_string(&["engines", "node"], "20.11.1").unwrap();
        assert_eq!(
            doc.text(),
            "{\r\n  \"engines\": {\r\n    \"node\": \"20.11.1\"\r\n  }\r\n}\r\n"
        );

        doc.set_string(&["packageManager"], "pnpm@9.15.4").unwrap();
        assert_eq!(doc.string_value(&["packageManager"]).as_deref(), Some("pnpm@9.15.4"));
        assert!(doc.text().contains("\"packageManager\": \"pnpm@9.15.4\""));
    }

    #[test]
    fn rejects_invalid_json() {
        assert!(JsonDoc::parse("").is_err());
        assert!(JsonDoc::parse("{").is_err());
        assert!(JsonDoc::parse("{\"a\":1,}").is_err());
        assert!(JsonDoc::parse("[1,2]").is_err());
        assert!(JsonDoc::parse("{\"a\":\"unterminated}").is_err());
    }

    #[test]
    fn reads_and_removes_string_fields() {
        let src = "{\n  \"packageManager\": \"pnpm@9.15.4\",\n  \"name\": \"app\"\n}\n";
        let mut doc = JsonDoc::parse(src).unwrap();
        assert_eq!(
            doc.string_value(&["packageManager"]).as_deref(),
            Some("pnpm@9.15.4")
        );
        assert!(doc.has(&["packageManager"]));
        assert_eq!(
            doc.remove(&["packageManager"]).unwrap().as_deref(),
            Some("pnpm@9.15.4")
        );
        assert!(!doc.has(&["packageManager"]));
        assert_eq!(doc.text(), "{\n  \"name\": \"app\"\n}\n");
    }
}

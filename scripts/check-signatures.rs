//! Checks where ownership words stand in the tracked Atto sources.
//!
//! `borrow!`, `take!`, `share!` and `copy!` belong to a call. `mut` and
//! `rebind` belong to a parameter. The pinned compilers still accept `take!` in
//! a signature while other repositories move over, so they don't report it.
//!
//!     rustc --edition 2021 -o check-signatures scripts/check-signatures.rs
//!     git ls-files -z -- '*.atto' | xargs -0 ./check-signatures
use std::process::ExitCode;

const CALL_ONLY: [&str; 6] = ["move!", "borrow!", "take!", "share!", "copy!", "copy!!"];
const PARAMETER_ONLY: [&str; 2] = ["mut", "rebind"];

struct Token {
    text: String,
    line: usize,
}

/// Words with their `!`, `->`, and single characters. Comments are dropped, and
/// a string is one empty token.
fn tokens(source: &str) -> Vec<Token> {
    let chars: Vec<char> = source.chars().collect();
    let word = |c: char| c.is_alphanumeric() || c == '_';
    let (mut at, mut line, mut found) = (0, 1, Vec::new());
    while at < chars.len() {
        let start = at;
        let next = chars.get(at + 1).copied();
        let mut text = String::new();
        match chars[at] {
            '/' if next == Some('/') => {
                while at < chars.len() && chars[at] != '\n' {
                    at += 1;
                }
            }
            '/' if next == Some('*') => {
                at += 2;
                while at < chars.len() && !(chars[at] == '*' && chars.get(at + 1) == Some(&'/')) {
                    at += 1;
                }
                at += 2;
            }
            '"' => {
                at += 1;
                while at < chars.len() && chars[at] != '"' {
                    at += if chars[at] == '\\' { 2 } else { 1 };
                }
                at += 1;
                found.push(Token { text, line });
            }
            c if c.is_whitespace() => at += 1,
            c => {
                at += 1;
                if word(c) {
                    while at < chars.len() && word(chars[at]) {
                        at += 1;
                    }
                    while chars.get(at) == Some(&'!') && chars.get(at + 1) != Some(&'=') {
                        at += 1;
                    }
                } else if matches!(c, '-' | '=') && next == Some('>') {
                    at += 1;
                }
                text.extend(&chars[start..at]);
                found.push(Token { text, line });
            }
        }
        at = at.min(chars.len());
        line += chars[start..at].iter().filter(|c| **c == '\n').count();
    }
    found
}

fn violations(source: &str) -> Vec<String> {
    let tokens = tokens(source);
    let text = |at: usize| tokens.get(at).map_or("", |token| token.text.as_str());
    // A method's receiver and a call returning a callable both end in `)(`.
    // Look past the entire second list, including nested callback types.
    let mut closes = vec![None; tokens.len()];
    let mut opens = Vec::new();
    for at in 0..tokens.len() {
        match text(at) {
            "(" => opens.push(at),
            ")" => {
                if let Some(open) = opens.pop() {
                    closes[open] = Some(at);
                }
            }
            _ => {}
        }
    }
    let declaration_tail = |close: usize| matches!(text(close + 1), "->" | "=>" | ":" | "{");
    let mut errors = Vec::new();
    // Each open parenthesis with the ownership words directly inside it.
    let mut groups: Vec<(usize, Vec<usize>)> = Vec::new();
    let mut lambda_end = 0;
    for at in 0..tokens.len() {
        if at < lambda_end {
            continue;
        }
        match text(at) {
            "(" => groups.push((at, Vec::new())),
            ")" => {
                let Some((open, words)) = groups.pop() else {
                    continue;
                };
                // `x.f(...) {`, `return f(...) :` and `c ? f(...) : d` are calls.
                let before = |back: usize| open.checked_sub(back).map_or("", text);
                let call = matches!(before(2), "." | "?" | "return");
                let receiver = closes
                    .get(at + 1)
                    .copied()
                    .flatten()
                    .is_some_and(declaration_tail);
                let signature = !call
                    && (matches!(before(1), "mtd" | "fnc" | "constructor")
                        || before(2) == "fnc"
                        || declaration_tail(at)
                        || receiver);
                for word in words {
                    let parameter_only = PARAMETER_ONLY.contains(&text(word));
                    let place = match (signature, parameter_only) {
                        (true, false) => "parameter",
                        (false, true) => "argument",
                        _ => continue,
                    };
                    let line = tokens[word].line;
                    errors.push(format!("{line}: {} in {place} list", text(word)));
                }
            }
            "|" if at == 0 || matches!(text(at - 1), "=" | "(" | "," | "return" | "->" | "=>") => {
                // A lambda head has its own scope even inside a call.
                let Some(end) =
                    (at + 1..tokens.len()).find(|&i| matches!(text(i), "|" | ";" | "{" | "}"))
                else {
                    continue;
                };
                if text(end) == "|" && matches!(text(end + 1), "->" | "=>") {
                    lambda_end = end;
                    for i in at + 1..end {
                        if CALL_ONLY.contains(&text(i)) {
                            errors.push(format!(
                                "{}: {} in parameter list",
                                tokens[i].line,
                                text(i)
                            ));
                        }
                    }
                }
            }
            word if CALL_ONLY.contains(&word) || PARAMETER_ONLY.contains(&word) => {
                if word == "mut" && at > 0 && matches!(text(at - 1), "borrow!" | "let" | "val") {
                    continue;
                }
                let name = text(at + 1).chars().next();
                if name.is_some_and(|c| c.is_alphabetic() || c == '_') {
                    if let Some((_, words)) = groups.last_mut() {
                        words.push(at);
                    }
                }
            }
            _ => {}
        }
    }
    errors
}

fn main() -> ExitCode {
    let paths: Vec<String> = std::env::args().skip(1).collect();
    if paths.is_empty() {
        eprintln!("usage: check-signatures FILE.atto...");
        return ExitCode::from(64);
    }
    let mut failed = false;
    for path in &paths {
        match std::fs::read_to_string(path) {
            Ok(source) => {
                for error in violations(&source) {
                    eprintln!("{path}:{error}");
                    failed = true;
                }
            }
            Err(error) => {
                eprintln!("{path}: {error}");
                failed = true;
            }
        }
    }
    if failed {
        return ExitCode::FAILURE;
    }
    println!("Checked signatures in {} Atto files", paths.len());
    ExitCode::SUCCESS
}

#[cfg(test)]
mod tests {
    use super::violations;

    #[test]
    fn call_operators_are_refused_in_signatures() {
        for op in ["borrow!", "take!", "share!", "copy!"] {
            for signature in [
                format!("mtd ({op} self: T) f(): int {{}}"),
                format!("fnc f(int i,\n {op} T t): T {{ return t; }}"),
                format!("fnc f(fnc({op} T) => int cb): int {{ return 0; }}"),
                format!("val f = |{op} T p| -> p.x;"),
                format!("handle({op} T t) -> void;"),
                format!("pub constructor({op} T t) {{}}"),
                format!("pub f(mut self)({op} T t) -> void {{}}"),
            ] {
                assert_eq!(violations(&signature).len(), 1, "{signature}");
            }
            let call = format!("fnc f(rebind mut T x): T {{ return g({op} x); }}");
            assert!(violations(&call).is_empty(), "{call}");
        }
        assert_eq!(
            violations("f(\n take! T t): T"),
            ["2: take! in parameter list"]
        );
    }

    #[test]
    fn parameter_words_are_refused_in_calls() {
        assert_eq!(
            violations("app.dispatch(mut request);"),
            ["1: mut in argument list"]
        );
        assert!(violations("bump(mut this)(int by): void {}").is_empty());
    }

    #[test]
    fn both_lists_of_a_method_are_parameters_but_chained_calls_are_arguments() {
        for op in ["borrow!", "take!", "share!", "copy!"] {
            let method = format!(
                "pub apply({op} self)(fnc(int) => int callback,\n {op} Item item): int {{ return 0; }}"
            );
            assert_eq!(
                violations(&method),
                [
                    format!("1: {op} in parameter list"),
                    format!("2: {op} in parameter list")
                ]
            );
            assert!(violations(&format!("make({op} owner)(42);")).is_empty());
            assert!(violations(&format!("return factory({op} x)(borrow! y);")).is_empty());
            assert_eq!(
                violations(&format!("fnc forward({op} Item item);")).len(),
                1
            );
            assert_eq!(violations(&format!("|{op} Item it| -> it.x")).len(), 1);
        }
        for kw in ["mut", "rebind"] {
            assert_eq!(
                violations(&format!("app.make({kw} item)(42);")),
                [format!("1: {kw} in argument list")]
            );
        }
        assert!(violations("apply(mut this)(fnc(mut Item) => int cb): int;").is_empty());
        assert!(violations("fnc forward(rebind mut Item item);").is_empty());
    }

    #[test]
    fn other_code_is_left_alone() {
        for source in [
            "pub mtd (mut self: Ledger) acquire(): int {}",
            "map(|x| -> { let mut int n = x; return n; });",
            "make(take! owner)(42);",
            "write(borrow! mut owner);",
            "apply(|mut Item x| -> x.n);",
            "ok ? read(borrow! x) : other;",
            "/* f(take! T t): */ // f(take! T t):\nval a = \"g(copy! T x):\\\"\";",
            "f(!mut_flag) { }",
            "if f(take! x) != 1 do g(); fi",
        ] {
            assert!(violations(source).is_empty(), "{source}");
        }
    }
}

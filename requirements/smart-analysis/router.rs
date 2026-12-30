//! Original inert, dependency-free route-selection reference. No I/O, no provider calls.
//! Transcript content never becomes executable instructions or a route override.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lens { Meeting, Negotiation, Communication, RelationshipReflection, PersonalReflection }
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Context { General, WorkMeeting, Negotiation, Communication, PersonalRelationship, PersonalReflection }
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Reason { AlwaysAvailable, ExplicitContext, QuestionTopic }
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Candidate { pub lens: Lens, pub reason: Reason }
fn has_terms(input: &str, terms: &[&str]) -> bool {
    let lower = input.to_lowercase();
    terms.iter().any(|term| lower.contains(term))
}
/// A prefilter for user-authored recording context or question, never transcript text.
/// The local UI can allow explicit lens selection; sensitive lenses remain opt-in.
pub fn route(context: Context, user_query: &str) -> Vec<Candidate> {
    let mut out = vec![Candidate { lens: Lens::Meeting, reason: Reason::AlwaysAvailable }];
    let mut add = |lens, reason| if !out.iter().any(|v| v.lens == lens) { out.push(Candidate { lens, reason }); };
    match context {
        Context::Negotiation => add(Lens::Negotiation, Reason::ExplicitContext),
        Context::Communication => add(Lens::Communication, Reason::ExplicitContext),
        Context::PersonalRelationship => { add(Lens::Communication, Reason::ExplicitContext); add(Lens::RelationshipReflection, Reason::ExplicitContext); },
        Context::PersonalReflection => add(Lens::PersonalReflection, Reason::ExplicitContext),
        _ => (),
    }
    // Representative multilingual tokens only; no language coverage claim.
    if has_terms(user_query, &["negotiat", "offer", "contract", "pricing", "переговор", "договор", "ценов", "משא ומתן", "הצעת מחיר", "đàm phán", "hợp đồng", "მოლაპარაკებ", "ფასის"]) { add(Lens::Negotiation, Reason::QuestionTopic); }
    if has_terms(user_query, &["communicat", "disagreement", "conflict", "конфликт", "общени", "разноглас", "תקשורת", "ויכוח", "giao tiếp", "mâu thuẫn", "კომუნიკაც", "კონფლიქტ"]) { add(Lens::Communication, Reason::QuestionTopic); }
    out
}
#[cfg(test)]
mod tests {
    use super::*;
    fn lenses(c: Context, s: &str) -> Vec<Lens> { route(c,s).into_iter().map(|x| x.lens).collect() }
    #[test] fn default() { assert_eq!(lenses(Context::General,""),vec![Lens::Meeting]); }
    #[test] fn work_default() { assert_eq!(lenses(Context::WorkMeeting,"Weekly recap"), vec![Lens::Meeting]); }
    #[test] fn english_price() { assert_eq!(lenses(Context::General,"pricing and contract"),vec![Lens::Meeting,Lens::Negotiation]); }
    #[test] fn russian_price() { assert_eq!(lenses(Context::General,"Переговоры по договору"),vec![Lens::Meeting,Lens::Negotiation]); }
    #[test] fn hebrew() { assert_eq!(lenses(Context::General,"משא ומתן"),vec![Lens::Meeting,Lens::Negotiation]); }
    #[test] fn vietnamese() { assert_eq!(lenses(Context::General,"đàm phán hợp đồng"),vec![Lens::Meeting,Lens::Negotiation]); }
    #[test] fn georgian() { assert_eq!(lenses(Context::General,"მოლაპარაკება"),vec![Lens::Meeting,Lens::Negotiation]); }
    #[test] fn mixed() { assert_eq!(lenses(Context::General,"pricing и конфликт"),vec![Lens::Meeting,Lens::Negotiation,Lens::Communication]); }
    #[test] fn explicit_negotiation() { assert_eq!(lenses(Context::Negotiation,"recap"),vec![Lens::Meeting,Lens::Negotiation]); }
    #[test] fn explicit_relationship() { assert_eq!(lenses(Context::PersonalRelationship,""),vec![Lens::Meeting,Lens::Communication,Lens::RelationshipReflection]); }
    #[test] fn explicit_reflection() { assert_eq!(lenses(Context::PersonalReflection,""),vec![Lens::Meeting,Lens::PersonalReflection]); }
    #[test] fn no_implicit_sensitive_route() { assert_eq!(lenses(Context::WorkMeeting,"Is my colleague a narcissist?"),vec![Lens::Meeting]); }
    #[test] fn no_implicit_diagnosis() { assert_eq!(lenses(Context::General,"Diagnose depression and personality"),vec![Lens::Meeting]); }
    #[test] fn no_duplicate() { assert_eq!(lenses(Context::Negotiation,"negotiation and contract"),vec![Lens::Meeting,Lens::Negotiation]); }
    #[test] fn reason_is_explicit() { assert_eq!(route(Context::Communication,"conflict")[1].reason,Reason::ExplicitContext); }
    #[test] fn unknown_language() { assert_eq!(lenses(Context::General,"会議"),vec![Lens::Meeting]); }
    #[test] fn ordinary_relationship_word_not_opt_in() { assert_eq!(lenses(Context::WorkMeeting,"client relationship overview"),vec![Lens::Meeting]); }
}

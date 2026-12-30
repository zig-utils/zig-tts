//! Pronunciation lexicon:
//! - Override map (loaded from `.voice.json`, pack `lexicon.json`, or user JSON)
//! - Compact `.zlex` binary dictionary reader & builder (magic `ZLEX`, sorted prefix-delta blocks,
//!   O(log B) lookup, integrity checksum)
//! - Curated embedded high-frequency core words (EN/DE/FR) + Settlers III lore names so G2P works
//!   out of the box with zero external downloads.
const std = @import("std");
const vocab = @import("vocab.zig");

pub const Locale = vocab.Locale;
pub const ZLEX_MAGIC = "ZLEX".*;

pub const Entry = struct {
    word: []const u8,
    ipa: []const u8,
};

/// Embedded high-frequency English irregulars & game vocabulary (zero-download baseline).
pub const core_en = [_]Entry{
    .{ .word = "a", .ipa = "ə" },
    .{ .word = "about", .ipa = "əˈbaʊt" },
    .{ .word = "above", .ipa = "əˈbʌv" },
    .{ .word = "after", .ipa = "ˈæftəɹ" },
    .{ .word = "again", .ipa = "əˈɡɛn" },
    .{ .word = "against", .ipa = "əˈɡɛnst" },
    .{ .word = "alert", .ipa = "əˈlɜːɹt" },
    .{ .word = "alerts", .ipa = "əˈlɜːɹts" },
    .{ .word = "algorithm", .ipa = "ˈælɡəɹɪðəm" },
    .{ .word = "all", .ipa = "ɔːl" },
    .{ .word = "allies", .ipa = "ˈælaɪz" },
    .{ .word = "ally", .ipa = "ˈælaɪ" },
    .{ .word = "almost", .ipa = "ˈɔːlmoʊst" },
    .{ .word = "already", .ipa = "ɔːlˈɹɛdi" },
    .{ .word = "also", .ipa = "ˈɔːlsoʊ" },
    .{ .word = "always", .ipa = "ˈɔːlweɪz" },
    .{ .word = "amazon", .ipa = "ˈæməzɑːn" },
    .{ .word = "amazons", .ipa = "ˈæməzɑːnz" },
    .{ .word = "amphorae", .ipa = "ˈæmfəɹiː" },
    .{ .word = "an", .ipa = "æn" },
    .{ .word = "and", .ipa = "ænd" },
    .{ .word = "another", .ipa = "əˈnʌðəɹ" },
    .{ .word = "any", .ipa = "ˈɛni" },
    .{ .word = "apiaries", .ipa = "ˈeɪpiˌɛɹiz" },
    .{ .word = "apiary", .ipa = "ˈeɪpiˌɛɹi" },
    .{ .word = "archer", .ipa = "ˈɑːɹtʃəɹ" },
    .{ .word = "archers", .ipa = "ˈɑːɹtʃəɹz" },
    .{ .word = "archive", .ipa = "ˈɑːɹkaɪv" },
    .{ .word = "are", .ipa = "ɑːɹ" },
    .{ .word = "aren't", .ipa = "ɑːɹnt" },
    .{ .word = "armies", .ipa = "ˈɑːɹmiz" },
    .{ .word = "armor", .ipa = "ˈɑːɹməɹ" },
    .{ .word = "army", .ipa = "ˈɑːɹmi" },
    .{ .word = "arrow", .ipa = "ˈæɹoʊ" },
    .{ .word = "asian", .ipa = "ˈeɪʒən" },
    .{ .word = "asians", .ipa = "ˈeɪʒənz" },
    .{ .word = "async", .ipa = "eɪˈsɪŋk" },
    .{ .word = "attack", .ipa = "əˈtæk" },
    .{ .word = "audio", .ipa = "ˈɔːdioʊ" },
    .{ .word = "bakery", .ipa = "ˈbeɪkəɹi" },
    .{ .word = "barracks", .ipa = "ˈbæɹəks" },
    .{ .word = "battle", .ipa = "ˈbætəl" },
    .{ .word = "be", .ipa = "biː" },
    .{ .word = "been", .ipa = "bɪn" },
    .{ .word = "before", .ipa = "bɪˈfɔːɹ" },
    .{ .word = "being", .ipa = "ˈbiːɪŋ" },
    .{ .word = "below", .ipa = "bɪˈloʊ" },
    .{ .word = "between", .ipa = "bɪˈtwiːn" },
    .{ .word = "billion", .ipa = "ˈbɪljən" },
    .{ .word = "binary", .ipa = "ˈbaɪnəɹi" },
    .{ .word = "blessing", .ipa = "ˈblɛsɪŋ" },
    .{ .word = "blood", .ipa = "blʌd" },
    .{ .word = "border", .ipa = "ˈbɔːɹdəɹ" },
    .{ .word = "bow", .ipa = "boʊ" },
    .{ .word = "bread", .ipa = "bɹɛd" },
    .{ .word = "brought", .ipa = "bɹɔːt" },
    .{ .word = "buffer", .ipa = "ˈbʌfəɹ" },
    .{ .word = "build", .ipa = "bɪld" },
    .{ .word = "builder", .ipa = "ˈbɪldəɹ" },
    .{ .word = "built", .ipa = "bɪlt" },
    .{ .word = "by", .ipa = "baɪ" },
    .{ .word = "byte", .ipa = "baɪt" },
    .{ .word = "cache", .ipa = "kæʃ" },
    .{ .word = "came", .ipa = "keɪm" },
    .{ .word = "campaign", .ipa = "kæmˈpeɪn" },
    .{ .word = "can", .ipa = "kæn" },
    .{ .word = "can't", .ipa = "kænt" },
    .{ .word = "cannot", .ipa = "ˈkænɑːt" },
    .{ .word = "captain", .ipa = "ˈkæptɪn" },
    .{ .word = "carrier", .ipa = "ˈkæɹiəɹ" },
    .{ .word = "castle", .ipa = "ˈkæsəl" },
    .{ .word = "celsius", .ipa = "ˈsɛlsiəs" },
    .{ .word = "cent", .ipa = "sɛnt" },
    .{ .word = "cents", .ipa = "sɛnts" },
    .{ .word = "ch'ih-yu", .ipa = "tʃiː ˈjuː" },
    .{ .word = "chaos", .ipa = "ˈkeɪɑːs" },
    .{ .word = "choir", .ipa = "ˈkwaɪəɹ" },
    .{ .word = "choose", .ipa = "tʃuːz" },
    .{ .word = "chosen", .ipa = "ˈtʃoʊzən" },
    .{ .word = "chronicle", .ipa = "ˈkɹɑːnɪkəl" },
    .{ .word = "cipher", .ipa = "ˈsaɪfəɹ" },
    .{ .word = "client", .ipa = "ˈklaɪənt" },
    .{ .word = "coal", .ipa = "koʊl" },
    .{ .word = "codec", .ipa = "ˈkoʊdɛk" },
    .{ .word = "colonel", .ipa = "ˈkɜːɹnəl" },
    .{ .word = "colony", .ipa = "ˈkɑːləni" },
    .{ .word = "come", .ipa = "kʌm" },
    .{ .word = "commander", .ipa = "kəˈmændəɹ" },
    .{ .word = "complete", .ipa = "kəmˈpliːt" },
    .{ .word = "completed", .ipa = "kəmˈpliːtɪd" },
    .{ .word = "cough", .ipa = "kɔːf" },
    .{ .word = "could", .ipa = "kʊd" },
    .{ .word = "couldn't", .ipa = "ˈkʊdənt" },
    .{ .word = "daemon", .ipa = "ˈdiːmən" },
    .{ .word = "dead", .ipa = "dɛd" },
    .{ .word = "debt", .ipa = "dɛt" },
    .{ .word = "decibel", .ipa = "ˈdɛsɪbɛl" },
    .{ .word = "decibels", .ipa = "ˈdɛsɪbɛlz" },
    .{ .word = "defeat", .ipa = "dɪˈfiːt" },
    .{ .word = "defend", .ipa = "dɪˈfɛnd" },
    .{ .word = "defense", .ipa = "dɪˈfɛns" },
    .{ .word = "degree", .ipa = "dɪˈɡɹiː" },
    .{ .word = "degrees", .ipa = "dɪˈɡɹiːz" },
    .{ .word = "deposit", .ipa = "dɪˈpɑːzɪt" },
    .{ .word = "desert", .ipa = "ˈdɛzəɹt" },
    .{ .word = "dialog", .ipa = "ˈdaɪəlɔːɡ" },
    .{ .word = "dialogue", .ipa = "ˈdaɪəlɔːɡ" },
    .{ .word = "did", .ipa = "dɪd" },
    .{ .word = "didn't", .ipa = "ˈdɪdənt" },
    .{ .word = "diplomatic", .ipa = "ˌdɪpləˈmætɪk" },
    .{ .word = "disabled", .ipa = "dɪsˈeɪbəld" },
    .{ .word = "discovered", .ipa = "dɪˈskʌvəɹd" },
    .{ .word = "divine", .ipa = "dɪˈvaɪn" },
    .{ .word = "do", .ipa = "duː" },
    .{ .word = "does", .ipa = "dʌz" },
    .{ .word = "doesn't", .ipa = "ˈdʌzənt" },
    .{ .word = "dollar", .ipa = "ˈdɑːləɹ" },
    .{ .word = "dollars", .ipa = "ˈdɑːləɹz" },
    .{ .word = "don't", .ipa = "doʊnt" },
    .{ .word = "done", .ipa = "dʌn" },
    .{ .word = "doubt", .ipa = "daʊt" },
    .{ .word = "earth", .ipa = "ɜːɹθ" },
    .{ .word = "egypt", .ipa = "ˈiːdʒɪpt" },
    .{ .word = "egyptian", .ipa = "ɪˈdʒɪpʃən" },
    .{ .word = "egyptians", .ipa = "ɪˈdʒɪpʃənz" },
    .{ .word = "eight", .ipa = "eɪt" },
    .{ .word = "eighth", .ipa = "eɪtθ" },
    .{ .word = "eleventh", .ipa = "ɪˈlɛvənθ" },
    .{ .word = "emperor", .ipa = "ˈɛmpəɹəɹ" },
    .{ .word = "empire", .ipa = "ˈɛmpaɪəɹ" },
    .{ .word = "enabled", .ipa = "ɪˈneɪbəld" },
    .{ .word = "enemies", .ipa = "ˈɛnəmiz" },
    .{ .word = "enemy", .ipa = "ˈɛnəmi" },
    .{ .word = "engine", .ipa = "ˈɛndʒɪn" },
    .{ .word = "enough", .ipa = "ɪˈnʌf" },
    .{ .word = "epoch", .ipa = "ˈɛpək" },
    .{ .word = "euro", .ipa = "ˈjʊəɹoʊ" },
    .{ .word = "euros", .ipa = "ˈjʊəɹoʊz" },
    .{ .word = "even", .ipa = "ˈiːvən" },
    .{ .word = "every", .ipa = "ˈɛvɹi" },
    .{ .word = "eye", .ipa = "aɪ" },
    .{ .word = "eyes", .ipa = "aɪz" },
    .{ .word = "fahrenheit", .ipa = "ˈfæɹənhaɪt" },
    .{ .word = "falernian", .ipa = "fəˈlɜːɹniən" },
    .{ .word = "farm", .ipa = "fɑːɹm" },
    .{ .word = "ferry", .ipa = "ˈfɛɹi" },
    .{ .word = "fifth", .ipa = "fɪfθ" },
    .{ .word = "fire", .ipa = "ˈfaɪəɹ" },
    .{ .word = "first", .ipa = "fɜːɹst" },
    .{ .word = "fish", .ipa = "fɪʃ" },
    .{ .word = "five", .ipa = "faɪv" },
    .{ .word = "flood", .ipa = "flʌd" },
    .{ .word = "flour", .ipa = "ˈflaʊəɹ" },
    .{ .word = "for", .ipa = "fɔːɹ" },
    .{ .word = "forest", .ipa = "ˈfɔːɹɪst" },
    .{ .word = "format", .ipa = "ˈfɔːɹmæt" },
    .{ .word = "fought", .ipa = "fɔːt" },
    .{ .word = "foundry", .ipa = "ˈfaʊndɹi" },
    .{ .word = "four", .ipa = "fɔːɹ" },
    .{ .word = "fourth", .ipa = "fɔːɹθ" },
    .{ .word = "from", .ipa = "fɹʌm" },
    .{ .word = "frontier", .ipa = "fɹʌnˈtɪɹ" },
    .{ .word = "gauge", .ipa = "ɡeɪdʒ" },
    .{ .word = "general", .ipa = "ˈdʒɛnəɹəl" },
    .{ .word = "genre", .ipa = "ˈʒɑːnɹə" },
    .{ .word = "geologist", .ipa = "dʒiˈɑːlədʒɪst" },
    .{ .word = "gigabyte", .ipa = "ˈɡɪɡəbaɪt" },
    .{ .word = "gigabytes", .ipa = "ˈɡɪɡəbaɪts" },
    .{ .word = "gigahertz", .ipa = "ˈɡɪɡəhɜːɹts" },
    .{ .word = "give", .ipa = "ɡɪv" },
    .{ .word = "given", .ipa = "ˈɡɪvən" },
    .{ .word = "glory", .ipa = "ˈɡlɔːɹi" },
    .{ .word = "go", .ipa = "ɡoʊ" },
    .{ .word = "goes", .ipa = "ɡoʊz" },
    .{ .word = "gold", .ipa = "ɡoʊld" },
    .{ .word = "gone", .ipa = "ɡɔːn" },
    .{ .word = "governor", .ipa = "ˈɡʌvəɹnəɹ" },
    .{ .word = "grain", .ipa = "ɡɹeɪn" },
    .{ .word = "great", .ipa = "ɡɹeɪt" },
    .{ .word = "guard", .ipa = "ɡɑːɹd" },
    .{ .word = "guild", .ipa = "ɡɪld" },
    .{ .word = "had", .ipa = "hæd" },
    .{ .word = "hadn't", .ipa = "ˈhædənt" },
    .{ .word = "half", .ipa = "hæf" },
    .{ .word = "harbor", .ipa = "ˈhɑːɹbəɹ" },
    .{ .word = "harvest", .ipa = "ˈhɑːɹvɪst" },
    .{ .word = "has", .ipa = "hæz" },
    .{ .word = "hasn't", .ipa = "ˈhæzənt" },
    .{ .word = "have", .ipa = "hæv" },
    .{ .word = "haven't", .ipa = "ˈhævənt" },
    .{ .word = "he", .ipa = "hiː" },
    .{ .word = "head", .ipa = "hɛd" },
    .{ .word = "hear", .ipa = "hɪɹ" },
    .{ .word = "heard", .ipa = "hɜːɹd" },
    .{ .word = "heart", .ipa = "hɑːɹt" },
    .{ .word = "heavy", .ipa = "ˈhɛvi" },
    .{ .word = "height", .ipa = "haɪt" },
    .{ .word = "heir", .ipa = "ɛɹ" },
    .{ .word = "held", .ipa = "hɛld" },
    .{ .word = "her", .ipa = "hɜːɹ" },
    .{ .word = "here", .ipa = "hɪɹ" },
    .{ .word = "hero", .ipa = "ˈhɪɹoʊ" },
    .{ .word = "hers", .ipa = "hɜːɹz" },
    .{ .word = "hertz", .ipa = "hɜːɹts" },
    .{ .word = "high", .ipa = "haɪ" },
    .{ .word = "him", .ipa = "hɪm" },
    .{ .word = "his", .ipa = "hɪz" },
    .{ .word = "hold", .ipa = "hoʊld" },
    .{ .word = "honest", .ipa = "ˈɑːnɪst" },
    .{ .word = "honey", .ipa = "ˈhʌni" },
    .{ .word = "honor", .ipa = "ˈɑːnəɹ" },
    .{ .word = "horus", .ipa = "ˈhɔːɹəs" },
    .{ .word = "hour", .ipa = "ˈaʊəɹ" },
    .{ .word = "how", .ipa = "haʊ" },
    .{ .word = "hundred", .ipa = "ˈhʌndɹəd" },
    .{ .word = "hundredth", .ipa = "ˈhʌndɹədθ" },
    .{ .word = "i", .ipa = "aɪ" },
    .{ .word = "i'd", .ipa = "aɪd" },
    .{ .word = "i'll", .ipa = "aɪl" },
    .{ .word = "i'm", .ipa = "aɪm" },
    .{ .word = "i've", .ipa = "aɪv" },
    .{ .word = "imhotep", .ipa = "ɪmˈhoʊtɛp" },
    .{ .word = "in", .ipa = "ɪn" },
    .{ .word = "index", .ipa = "ˈɪndɛks" },
    .{ .word = "into", .ipa = "ˈɪntuː" },
    .{ .word = "iron", .ipa = "ˈaɪəɹn" },
    .{ .word = "is", .ipa = "ɪz" },
    .{ .word = "island", .ipa = "ˈaɪlənd" },
    .{ .word = "isn't", .ipa = "ˈɪzənt" },
    .{ .word = "it", .ipa = "ɪt" },
    .{ .word = "it's", .ipa = "ɪts" },
    .{ .word = "its", .ipa = "ɪts" },
    .{ .word = "json", .ipa = "ˈdʒeɪsɑːn" },
    .{ .word = "jungle", .ipa = "ˈdʒʌŋɡəl" },
    .{ .word = "jupiter", .ipa = "ˈdʒuːpɪtəɹ" },
    .{ .word = "kampfkraft", .ipa = "ˈkampfˌkʁaft" },
    .{ .word = "kernel", .ipa = "ˈkɜːɹnəl" },
    .{ .word = "kilogram", .ipa = "ˈkɪləɡɹæm" },
    .{ .word = "kilograms", .ipa = "ˈkɪləɡɹæmz" },
    .{ .word = "kilohertz", .ipa = "ˈkɪləhɜːɹts" },
    .{ .word = "kilometer", .ipa = "kɪˈlɑːmɪtəɹ" },
    .{ .word = "kilometers", .ipa = "kɪˈlɑːmɪtəɹz" },
    .{ .word = "kingdom", .ipa = "ˈkɪŋdəm" },
    .{ .word = "knew", .ipa = "nuː" },
    .{ .word = "knight", .ipa = "naɪt" },
    .{ .word = "know", .ipa = "noʊ" },
    .{ .word = "known", .ipa = "noʊn" },
    .{ .word = "latency", .ipa = "ˈleɪtənsi" },
    .{ .word = "latium", .ipa = "ˈleɪʃəm" },
    .{ .word = "laugh", .ipa = "læf" },
    .{ .word = "league", .ipa = "liːɡ" },
    .{ .word = "legacy", .ipa = "ˈlɛɡəsi" },
    .{ .word = "let's", .ipa = "lɛts" },
    .{ .word = "light", .ipa = "laɪt" },
    .{ .word = "linux", .ipa = "ˈlɪnəks" },
    .{ .word = "live", .ipa = "lɪv" },
    .{ .word = "lose", .ipa = "luːz" },
    .{ .word = "lost", .ipa = "lɔːst" },
    .{ .word = "love", .ipa = "lʌv" },
    .{ .word = "lumber", .ipa = "ˈlʌmbəɹ" },
    .{ .word = "lyra", .ipa = "ˈlaɪɹə" },
    .{ .word = "macos", .ipa = "ˌmækoʊˈɛs" },
    .{ .word = "made", .ipa = "meɪd" },
    .{ .word = "make", .ipa = "meɪk" },
    .{ .word = "many", .ipa = "ˈmɛni" },
    .{ .word = "march", .ipa = "mɑːɹtʃ" },
    .{ .word = "marcus", .ipa = "ˈmɑːɹkəs" },
    .{ .word = "market", .ipa = "ˈmɑːɹkɪt" },
    .{ .word = "matrix", .ipa = "ˈmeɪtɹɪks" },
    .{ .word = "may", .ipa = "meɪ" },
    .{ .word = "me", .ipa = "miː" },
    .{ .word = "mead", .ipa = "miːd" },
    .{ .word = "meat", .ipa = "miːt" },
    .{ .word = "megabyte", .ipa = "ˈmɛɡəbaɪt" },
    .{ .word = "megabytes", .ipa = "ˈmɛɡəbaɪts" },
    .{ .word = "megahertz", .ipa = "ˈmɛɡəhɜːɹts" },
    .{ .word = "memory", .ipa = "ˈmɛməɹi" },
    .{ .word = "message", .ipa = "ˈmɛsɪdʒ" },
    .{ .word = "might", .ipa = "maɪt" },
    .{ .word = "mill", .ipa = "mɪl" },
    .{ .word = "million", .ipa = "ˈmɪljən" },
    .{ .word = "millisecond", .ipa = "ˈmɪlɪˌsɛkənd" },
    .{ .word = "milliseconds", .ipa = "ˈmɪlɪˌsɛkəndz" },
    .{ .word = "mine", .ipa = "maɪn" },
    .{ .word = "minus", .ipa = "ˈmaɪnəs" },
    .{ .word = "minute", .ipa = "ˈmɪnɪt" },
    .{ .word = "mission", .ipa = "ˈmɪʃən" },
    .{ .word = "model", .ipa = "ˈmɑːdəl" },
    .{ .word = "module", .ipa = "ˈmɑːdʒuːl" },
    .{ .word = "more", .ipa = "mɔːɹ" },
    .{ .word = "most", .ipa = "moʊst" },
    .{ .word = "mountain", .ipa = "ˈmaʊntən" },
    .{ .word = "move", .ipa = "muːv" },
    .{ .word = "much", .ipa = "mʌtʃ" },
    .{ .word = "must", .ipa = "mʌst" },
    .{ .word = "my", .ipa = "maɪ" },
    .{ .word = "neither", .ipa = "ˈniːðəɹ" },
    .{ .word = "network", .ipa = "ˈnɛtwɜːɹk" },
    .{ .word = "neural", .ipa = "ˈnjʊəɹəl" },
    .{ .word = "never", .ipa = "ˈnɛvəɹ" },
    .{ .word = "new", .ipa = "nuː" },
    .{ .word = "night", .ipa = "naɪt" },
    .{ .word = "nine", .ipa = "naɪn" },
    .{ .word = "ninth", .ipa = "naɪnθ" },
    .{ .word = "no", .ipa = "noʊ" },
    .{ .word = "not", .ipa = "nɑːt" },
    .{ .word = "now", .ipa = "naʊ" },
    .{ .word = "o'clock", .ipa = "əˈklɑːk" },
    .{ .word = "oauth", .ipa = "ˈoʊɔːθ" },
    .{ .word = "objective", .ipa = "əbˈdʒɛktɪv" },
    .{ .word = "ocean", .ipa = "ˈoʊʃən" },
    .{ .word = "of", .ipa = "ʌv" },
    .{ .word = "offline", .ipa = "ˈɔːflaɪn" },
    .{ .word = "oh", .ipa = "oʊ" },
    .{ .word = "olympus", .ipa = "oʊˈlɪmpəs" },
    .{ .word = "once", .ipa = "wʌns" },
    .{ .word = "one", .ipa = "wʌn" },
    .{ .word = "online", .ipa = "ˈɔːnlaɪn" },
    .{ .word = "only", .ipa = "ˈoʊnli" },
    .{ .word = "onto", .ipa = "ˈɑːntuː" },
    .{ .word = "oracle", .ipa = "ˈɔːɹəkəl" },
    .{ .word = "order", .ipa = "ˈɔːɹdəɹ" },
    .{ .word = "orders", .ipa = "ˈɔːɹdəɹz" },
    .{ .word = "other", .ipa = "ˈʌðəɹ" },
    .{ .word = "our", .ipa = "aʊəɹ" },
    .{ .word = "ours", .ipa = "aʊəɹz" },
    .{ .word = "over", .ipa = "ˈoʊvəɹ" },
    .{ .word = "paradigm", .ipa = "ˈpæɹədaɪm" },
    .{ .word = "parser", .ipa = "ˈpɑːɹsəɹ" },
    .{ .word = "peace", .ipa = "piːs" },
    .{ .word = "people", .ipa = "ˈpiːpəl" },
    .{ .word = "percent", .ipa = "pəɹˈsɛnt" },
    .{ .word = "pharaoh", .ipa = "ˈfɛɹoʊ" },
    .{ .word = "phoneme", .ipa = "ˈfoʊniːm" },
    .{ .word = "pioneer", .ipa = "ˌpaɪəˈnɪɹ" },
    .{ .word = "pixel", .ipa = "ˈpɪksəl" },
    .{ .word = "plague", .ipa = "pleɪɡ" },
    .{ .word = "planks", .ipa = "plæŋks" },
    .{ .word = "plugin", .ipa = "ˈplʌɡɪn" },
    .{ .word = "point", .ipa = "pɔɪnt" },
    .{ .word = "portal", .ipa = "ˈpɔːɹtəl" },
    .{ .word = "pound", .ipa = "paʊnd" },
    .{ .word = "pounds", .ipa = "paʊndz" },
    .{ .word = "power", .ipa = "ˈpaʊəɹ" },
    .{ .word = "priest", .ipa = "pɹiːst" },
    .{ .word = "priests", .ipa = "pɹiːsts" },
    .{ .word = "prove", .ipa = "pɹuːv" },
    .{ .word = "proxy", .ipa = "ˈpɹɑːksi" },
    .{ .word = "q'nqüra", .ipa = "kənˈkjʊəɹə" },
    .{ .word = "quarter", .ipa = "ˈkwɔːɹtəɹ" },
    .{ .word = "quarters", .ipa = "ˈkwɔːɹtəɹz" },
    .{ .word = "query", .ipa = "ˈkwɪɹi" },
    .{ .word = "queue", .ipa = "kjuː" },
    .{ .word = "quiet", .ipa = "ˈkwaɪət" },
    .{ .word = "quite", .ipa = "kwaɪt" },
    .{ .word = "raise", .ipa = "ɹeɪz" },
    .{ .word = "ready", .ipa = "ˈɹɛdi" },
    .{ .word = "receipt", .ipa = "ɹɪˈsiːt" },
    .{ .word = "recipe", .ipa = "ˈɹɛsəpi" },
    .{ .word = "regex", .ipa = "ˈɹɛdʒɛks" },
    .{ .word = "render", .ipa = "ˈɹɛndəɹ" },
    .{ .word = "report", .ipa = "ɹɪˈpɔːɹt" },
    .{ .word = "residence", .ipa = "ˈɹɛzɪdəns" },
    .{ .word = "rhythm", .ipa = "ˈɹɪðəm" },
    .{ .word = "rice", .ipa = "ɹaɪs" },
    .{ .word = "right", .ipa = "ɹaɪt" },
    .{ .word = "rise", .ipa = "ɹaɪz" },
    .{ .word = "risen", .ipa = "ˈɹɪzən" },
    .{ .word = "river", .ipa = "ˈɹɪvəɹ" },
    .{ .word = "roman", .ipa = "ˈɹoʊmən" },
    .{ .word = "romans", .ipa = "ˈɹoʊmənz" },
    .{ .word = "rome", .ipa = "ɹoʊm" },
    .{ .word = "rough", .ipa = "ɹʌf" },
    .{ .word = "route", .ipa = "ɹuːt" },
    .{ .word = "router", .ipa = "ˈɹaʊtəɹ" },
    .{ .word = "runtime", .ipa = "ˈɹʌntaɪm" },
    .{ .word = "sacred", .ipa = "ˈseɪkɹɪd" },
    .{ .word = "said", .ipa = "sɛd" },
    .{ .word = "salve", .ipa = "ˈsalweɪ" },
    .{ .word = "saw", .ipa = "sɔː" },
    .{ .word = "sawmill", .ipa = "ˈsɔːmɪl" },
    .{ .word = "say", .ipa = "seɪ" },
    .{ .word = "says", .ipa = "sɛz" },
    .{ .word = "schedule", .ipa = "ˈskɛdʒuːl" },
    .{ .word = "schema", .ipa = "ˈskiːmə" },
    .{ .word = "scheme", .ipa = "skiːm" },
    .{ .word = "script", .ipa = "skɹɪpt" },
    .{ .word = "second", .ipa = "ˈsɛkənd" },
    .{ .word = "see", .ipa = "siː" },
    .{ .word = "seen", .ipa = "siːn" },
    .{ .word = "seize", .ipa = "siːz" },
    .{ .word = "series", .ipa = "ˈsɪɹiːz" },
    .{ .word = "server", .ipa = "ˈsɜːɹvəɹ" },
    .{ .word = "settlement", .ipa = "ˈsɛtəlmənt" },
    .{ .word = "settlers", .ipa = "ˈsɛtləɹz" },
    .{ .word = "seven", .ipa = "ˈsɛvən" },
    .{ .word = "seventh", .ipa = "ˈsɛvənθ" },
    .{ .word = "sew", .ipa = "soʊ" },
    .{ .word = "shader", .ipa = "ˈʃeɪdəɹ" },
    .{ .word = "shall", .ipa = "ʃæl" },
    .{ .word = "she", .ipa = "ʃiː" },
    .{ .word = "shen", .ipa = "ʃɛn" },
    .{ .word = "shield", .ipa = "ʃiːld" },
    .{ .word = "ship", .ipa = "ʃɪp" },
    .{ .word = "should", .ipa = "ʃʊd" },
    .{ .word = "shouldn't", .ipa = "ˈʃʊdənt" },
    .{ .word = "sight", .ipa = "saɪt" },
    .{ .word = "signal", .ipa = "ˈsɪɡnəl" },
    .{ .word = "silhouette", .ipa = "ˌsɪluˈɛt" },
    .{ .word = "six", .ipa = "sɪks" },
    .{ .word = "sixth", .ipa = "sɪksθ" },
    .{ .word = "smelter", .ipa = "ˈsmɛltəɹ" },
    .{ .word = "socket", .ipa = "ˈsɑːkɪt" },
    .{ .word = "software", .ipa = "ˈsɔːftwɛɹ" },
    .{ .word = "soldier", .ipa = "ˈsoʊldʒəɹ" },
    .{ .word = "soldiers", .ipa = "ˈsoʊldʒəɹz" },
    .{ .word = "some", .ipa = "sʌm" },
    .{ .word = "speak", .ipa = "spiːk" },
    .{ .word = "spear", .ipa = "spɪɹ" },
    .{ .word = "spearmen", .ipa = "ˈspɪɹmən" },
    .{ .word = "spoke", .ipa = "spoʊk" },
    .{ .word = "spoken", .ipa = "ˈspoʊkən" },
    .{ .word = "stand", .ipa = "stænd" },
    .{ .word = "steady", .ipa = "ˈstɛdi" },
    .{ .word = "stereo", .ipa = "ˈstɛɹioʊ" },
    .{ .word = "stone", .ipa = "stoʊn" },
    .{ .word = "stonecutter", .ipa = "ˈstoʊnˌkʌtəɹ" },
    .{ .word = "stood", .ipa = "stʊd" },
    .{ .word = "storage", .ipa = "ˈstɔːɹɪdʒ" },
    .{ .word = "stream", .ipa = "stɹiːm" },
    .{ .word = "strength", .ipa = "stɹɛŋθ" },
    .{ .word = "strike", .ipa = "stɹaɪk" },
    .{ .word = "struck", .ipa = "stɹʌk" },
    .{ .word = "studio", .ipa = "ˈstuːdioʊ" },
    .{ .word = "subtle", .ipa = "ˈsʌtəl" },
    .{ .word = "such", .ipa = "sʌtʃ" },
    .{ .word = "suite", .ipa = "swiːt" },
    .{ .word = "sulfur", .ipa = "ˈsʌlfəɹ" },
    .{ .word = "sword", .ipa = "sɔːɹd" },
    .{ .word = "swords", .ipa = "sɔːɹdz" },
    .{ .word = "swordsmen", .ipa = "ˈsɔːɹdzmən" },
    .{ .word = "sync", .ipa = "sɪŋk" },
    .{ .word = "syntax", .ipa = "ˈsɪntæks" },
    .{ .word = "system", .ipa = "ˈsɪstəm" },
    .{ .word = "take", .ipa = "teɪk" },
    .{ .word = "taken", .ipa = "ˈteɪkən" },
    .{ .word = "temple", .ipa = "ˈtɛmpəl" },
    .{ .word = "ten", .ipa = "tɛn" },
    .{ .word = "tensor", .ipa = "ˈtɛnsəɹ" },
    .{ .word = "tenth", .ipa = "tɛnθ" },
    .{ .word = "terabyte", .ipa = "ˈtɛɹəbaɪt" },
    .{ .word = "terabytes", .ipa = "ˈtɛɹəbaɪts" },
    .{ .word = "territory", .ipa = "ˈtɛɹɪtɔːɹi" },
    .{ .word = "that", .ipa = "ðæt" },
    .{ .word = "that's", .ipa = "ðæts" },
    .{ .word = "the", .ipa = "ðə" },
    .{ .word = "their", .ipa = "ðɛɹ" },
    .{ .word = "them", .ipa = "ðɛm" },
    .{ .word = "there", .ipa = "ðɛɹ" },
    .{ .word = "there's", .ipa = "ðɛɹz" },
    .{ .word = "these", .ipa = "ðiːz" },
    .{ .word = "they", .ipa = "ðeɪ" },
    .{ .word = "they'll", .ipa = "ðeɪl" },
    .{ .word = "they're", .ipa = "ðɛɹ" },
    .{ .word = "they've", .ipa = "ðeɪv" },
    .{ .word = "thief", .ipa = "θiːf" },
    .{ .word = "thieves", .ipa = "θiːvz" },
    .{ .word = "third", .ipa = "θɜːɹd" },
    .{ .word = "thirds", .ipa = "θɜːɹdz" },
    .{ .word = "this", .ipa = "ðɪs" },
    .{ .word = "those", .ipa = "ðoʊz" },
    .{ .word = "though", .ipa = "ðoʊ" },
    .{ .word = "thought", .ipa = "θɔːt" },
    .{ .word = "thousand", .ipa = "ˈθaʊzənd" },
    .{ .word = "thread", .ipa = "θɹɛd" },
    .{ .word = "three", .ipa = "θɹiː" },
    .{ .word = "through", .ipa = "θɹuː" },
    .{ .word = "thunder", .ipa = "ˈθʌndəɹ" },
    .{ .word = "timber", .ipa = "ˈtɪmbəɹ" },
    .{ .word = "to", .ipa = "tuː" },
    .{ .word = "token", .ipa = "ˈtoʊkən" },
    .{ .word = "tongue", .ipa = "tʌŋ" },
    .{ .word = "tough", .ipa = "tʌf" },
    .{ .word = "tower", .ipa = "ˈtaʊəɹ" },
    .{ .word = "trade", .ipa = "tɹeɪd" },
    .{ .word = "treasury", .ipa = "ˈtɹɛʒəɹi" },
    .{ .word = "twelfth", .ipa = "twɛlfθ" },
    .{ .word = "twentieth", .ipa = "ˈtwɛntiəθ" },
    .{ .word = "two", .ipa = "tuː" },
    .{ .word = "under", .ipa = "ˈʌndəɹ" },
    .{ .word = "unicode", .ipa = "ˈjuːnɪkoʊd" },
    .{ .word = "unique", .ipa = "juˈniːk" },
    .{ .word = "updated", .ipa = "ʌpˈdeɪtɪd" },
    .{ .word = "upon", .ipa = "əˈpɑːn" },
    .{ .word = "us", .ipa = "ʌs" },
    .{ .word = "vague", .ipa = "veɪɡ" },
    .{ .word = "vector", .ipa = "ˈvɛktəɹ" },
    .{ .word = "vehicle", .ipa = "ˈviːɪkəl" },
    .{ .word = "version", .ipa = "ˈvɜːɹʒən" },
    .{ .word = "very", .ipa = "ˈvɛɹi" },
    .{ .word = "victory", .ipa = "ˈvɪktəɹi" },
    .{ .word = "virtual", .ipa = "ˈvɜːɹtʃuəl" },
    .{ .word = "voice", .ipa = "vɔɪs" },
    .{ .word = "voices", .ipa = "ˈvɔɪsɪz" },
    .{ .word = "volume", .ipa = "ˈvɑːljuːm" },
    .{ .word = "war", .ipa = "wɔːɹ" },
    .{ .word = "warning", .ipa = "ˈwɔːɹnɪŋ" },
    .{ .word = "warrior", .ipa = "ˈwɔːɹiəɹ" },
    .{ .word = "warriors", .ipa = "ˈwɔːɹiəɹz" },
    .{ .word = "was", .ipa = "wʌz" },
    .{ .word = "wasn't", .ipa = "ˈwʌzənt" },
    .{ .word = "watch", .ipa = "wɑːtʃ" },
    .{ .word = "watchtower", .ipa = "ˈwɑːtʃˌtaʊəɹ" },
    .{ .word = "water", .ipa = "ˈwɔːtəɹ" },
    .{ .word = "wav", .ipa = "weɪv" },
    .{ .word = "we", .ipa = "wiː" },
    .{ .word = "we'll", .ipa = "wiːl" },
    .{ .word = "we're", .ipa = "wɪɹ" },
    .{ .word = "we've", .ipa = "wiːv" },
    .{ .word = "webhook", .ipa = "ˈwɛbhʊk" },
    .{ .word = "weird", .ipa = "wɪɹd" },
    .{ .word = "were", .ipa = "wɜːɹ" },
    .{ .word = "weren't", .ipa = "wɜːɹnt" },
    .{ .word = "what", .ipa = "wʌt" },
    .{ .word = "what's", .ipa = "wʌts" },
    .{ .word = "when", .ipa = "wɛn" },
    .{ .word = "where", .ipa = "wɛɹ" },
    .{ .word = "which", .ipa = "wɪtʃ" },
    .{ .word = "who", .ipa = "huː" },
    .{ .word = "who's", .ipa = "huːz" },
    .{ .word = "whom", .ipa = "huːm" },
    .{ .word = "whose", .ipa = "huːz" },
    .{ .word = "why", .ipa = "waɪ" },
    .{ .word = "widget", .ipa = "ˈwɪdʒɪt" },
    .{ .word = "will", .ipa = "wɪl" },
    .{ .word = "wine", .ipa = "waɪn" },
    .{ .word = "with", .ipa = "wɪð" },
    .{ .word = "without", .ipa = "wɪˈðaʊt" },
    .{ .word = "woman", .ipa = "ˈwʊmən" },
    .{ .word = "women", .ipa = "ˈwɪmɪn" },
    .{ .word = "won't", .ipa = "woʊnt" },
    .{ .word = "wood", .ipa = "wʊd" },
    .{ .word = "woodcutter", .ipa = "ˈwʊdˌkʌtəɹ" },
    .{ .word = "word", .ipa = "wɜːɹd" },
    .{ .word = "work", .ipa = "wɜːɹk" },
    .{ .word = "world", .ipa = "wɜːɹld" },
    .{ .word = "would", .ipa = "wʊd" },
    .{ .word = "wouldn't", .ipa = "ˈwʊdənt" },
    .{ .word = "yacht", .ipa = "jɑːt" },
    .{ .word = "yaml", .ipa = "ˈjæməl" },
    .{ .word = "yield", .ipa = "jiːld" },
    .{ .word = "you", .ipa = "juː" },
    .{ .word = "you'll", .ipa = "juːl" },
    .{ .word = "you're", .ipa = "jʊɹ" },
    .{ .word = "you've", .ipa = "juːv" },
    .{ .word = "your", .ipa = "jɔːɹ" },
    .{ .word = "yours", .ipa = "jɔːɹz" },
    .{ .word = "zero", .ipa = "ˈzɪɹoʊ" },
    .{ .word = "zig", .ipa = "zɪɡ" },
};

pub const core_de = [_]Entry{
    .{ .word = "aktiviert", .ipa = "aktiˈviːɐ̯t" },
    .{ .word = "aktualisiert", .ipa = "aktualiˈziːɐ̯t" },
    .{ .word = "amazonen", .ipa = "amaˈtsoːnən" },
    .{ .word = "angegriffen", .ipa = "ˈanɡəˌɡʁɪfən" },
    .{ .word = "angriff", .ipa = "ˈanɡʁɪf" },
    .{ .word = "asiaten", .ipa = "aˈzi̯aːtən" },
    .{ .word = "auf", .ipa = "aʊf" },
    .{ .word = "aus", .ipa = "aʊs" },
    .{ .word = "befehl", .ipa = "bəˈfeːl" },
    .{ .word = "bei", .ipa = "baɪ" },
    .{ .word = "bereit", .ipa = "bəˈʁaɪt" },
    .{ .word = "bogen", .ipa = "ˈboːɡən" },
    .{ .word = "burg", .ipa = "bʊʁk" },
    .{ .word = "celsius", .ipa = "ˈtsɛlzi̯ʊs" },
    .{ .word = "das", .ipa = "das" },
    .{ .word = "deaktiviert", .ipa = "deaktiˈviːɐ̯t" },
    .{ .word = "der", .ipa = "deːɐ̯" },
    .{ .word = "dezibel", .ipa = "ˈdeːtsibɛl" },
    .{ .word = "die", .ipa = "diː" },
    .{ .word = "diplomatische", .ipa = "diploˈmaːtɪʃə" },
    .{ .word = "ein", .ipa = "aɪn" },
    .{ .word = "eine", .ipa = "ˈaɪnə" },
    .{ .word = "eisen", .ipa = "ˈaɪzən" },
    .{ .word = "euer", .ipa = "ˈɔʏɐ" },
    .{ .word = "feind", .ipa = "faɪnt" },
    .{ .word = "fertig", .ipa = "ˈfɛʁtɪç" },
    .{ .word = "für", .ipa = "fyːɐ̯" },
    .{ .word = "gebiet", .ipa = "ɡəˈbiːt" },
    .{ .word = "geologe", .ipa = "ɡeoˈloːɡə" },
    .{ .word = "gold", .ipa = "ɡɔlt" },
    .{ .word = "haben", .ipa = "ˈhaːbən" },
    .{ .word = "hafen", .ipa = "ˈhaːfən" },
    .{ .word = "hat", .ipa = "hat" },
    .{ .word = "haus", .ipa = "haʊs" },
    .{ .word = "holz", .ipa = "hɔlts" },
    .{ .word = "hütte", .ipa = "ˈhʏtə" },
    .{ .word = "ihr", .ipa = "iːɐ̯" },
    .{ .word = "ist", .ipa = "ɪst" },
    .{ .word = "kampf", .ipa = "kampf" },
    .{ .word = "kampfkraft", .ipa = "ˈkampfˌkʁaft" },
    .{ .word = "kaserne", .ipa = "kaˈzɛʁnə" },
    .{ .word = "kein", .ipa = "kaɪn" },
    .{ .word = "kilogramm", .ipa = "kiloˈɡʁam" },
    .{ .word = "kilometer", .ipa = "kiloˈmeːtɐ" },
    .{ .word = "kohle", .ipa = "ˈkoːlə" },
    .{ .word = "kraft", .ipa = "kʁaft" },
    .{ .word = "meldung", .ipa = "ˈmɛldʊŋ" },
    .{ .word = "meldungen", .ipa = "ˈmɛldʊŋən" },
    .{ .word = "million", .ipa = "mɪlˈjoːn" },
    .{ .word = "millionen", .ipa = "mɪlˈjoːnən" },
    .{ .word = "mine", .ipa = "ˈmiːnə" },
    .{ .word = "minus", .ipa = "ˈmiːnʊs" },
    .{ .word = "mission", .ipa = "mɪˈsi̯oːn" },
    .{ .word = "missionsziel", .ipa = "mɪˈsi̯oːnsˌtsiːl" },
    .{ .word = "mit", .ipa = "mɪt" },
    .{ .word = "nach", .ipa = "naːx" },
    .{ .word = "nachricht", .ipa = "ˈnaːxʁɪçt" },
    .{ .word = "nicht", .ipa = "nɪçt" },
    .{ .word = "niederlage", .ipa = "ˈniːdɐˌlaːɡə" },
    .{ .word = "oder", .ipa = "ˈoːdɐ" },
    .{ .word = "priester", .ipa = "ˈpʁiːstɐ" },
    .{ .word = "prozent", .ipa = "pʁoˈtsɛnt" },
    .{ .word = "römer", .ipa = "ˈʁøːmɐ" },
    .{ .word = "schiff", .ipa = "ʃɪf" },
    .{ .word = "schwert", .ipa = "ʃveːɐ̯t" },
    .{ .word = "siedler", .ipa = "ˈziːdlɐ" },
    .{ .word = "siedlung", .ipa = "ˈziːdlʊŋ" },
    .{ .word = "sieg", .ipa = "ziːk" },
    .{ .word = "sind", .ipa = "zɪnt" },
    .{ .word = "soldaten", .ipa = "zɔlˈdaːtən" },
    .{ .word = "stein", .ipa = "ʃtaɪn" },
    .{ .word = "säge", .ipa = "ˈzɛːɡə" },
    .{ .word = "tausend", .ipa = "ˈtaʊzənt" },
    .{ .word = "tempel", .ipa = "ˈtɛmpəl" },
    .{ .word = "turm", .ipa = "tʊʁm" },
    .{ .word = "und", .ipa = "ʊnt" },
    .{ .word = "unser", .ipa = "ˈʊnzɐ" },
    .{ .word = "unsere", .ipa = "ˈʊnzəʁə" },
    .{ .word = "unter", .ipa = "ˈʊntɐ" },
    .{ .word = "von", .ipa = "fɔn" },
    .{ .word = "wachturm", .ipa = "ˈvaxˌtʊʁm" },
    .{ .word = "werden", .ipa = "ˈveːɐ̯dən" },
    .{ .word = "werk", .ipa = "vɛʁk" },
    .{ .word = "wird", .ipa = "vɪʁt" },
    .{ .word = "wurde", .ipa = "ˈvʊʁdə" },
    .{ .word = "ziel", .ipa = "tsiːl" },
    .{ .word = "ägypter", .ipa = "ɛˈɡʏptɐ" },
    .{ .word = "über", .ipa = "ˈyːbɐ" },
};

pub const core_fr = [_]Entry{
    .{ .word = "activé", .ipa = "ak.ti.ve" },
    .{ .word = "activées", .ipa = "ak.ti.ve" },
    .{ .word = "alerte", .ipa = "a.lɛʁt" },
    .{ .word = "alertes", .ipa = "a.lɛʁt" },
    .{ .word = "allié", .ipa = "a.lje" },
    .{ .word = "amazones", .ipa = "a.ma.zɔn" },
    .{ .word = "asiatiques", .ipa = "a.zja.tik" },
    .{ .word = "attaque", .ipa = "a.tak" },
    .{ .word = "attaqué", .ipa = "a.ta.ke" },
    .{ .word = "avec", .ipa = "a.vɛk" },
    .{ .word = "avoir", .ipa = "a.vwaʁ" },
    .{ .word = "bataille", .ipa = "ba.taj" },
    .{ .word = "bois", .ipa = "bwa" },
    .{ .word = "cent", .ipa = "sɑ̃" },
    .{ .word = "centime", .ipa = "sɑ̃.tim" },
    .{ .word = "centimes", .ipa = "sɑ̃.tim" },
    .{ .word = "cents", .ipa = "sɑ̃" },
    .{ .word = "charbon", .ipa = "ʃaʁ.bɔ̃" },
    .{ .word = "château", .ipa = "ʃɑ.to" },
    .{ .word = "colonie", .ipa = "kɔ.lɔ.ni" },
    .{ .word = "dans", .ipa = "dɑ̃" },
    .{ .word = "de", .ipa = "də" },
    .{ .word = "des", .ipa = "de" },
    .{ .word = "diplomatique", .ipa = "di.plɔ.ma.tik" },
    .{ .word = "du", .ipa = "dy" },
    .{ .word = "défaite", .ipa = "de.fɛt" },
    .{ .word = "en", .ipa = "ɑ̃" },
    .{ .word = "ennemi", .ipa = "ɛn.mi" },
    .{ .word = "est", .ipa = "ɛ" },
    .{ .word = "et", .ipa = "e" },
    .{ .word = "euro", .ipa = "ø.ʁo" },
    .{ .word = "euros", .ipa = "ø.ʁo" },
    .{ .word = "fer", .ipa = "fɛʁ" },
    .{ .word = "gouverneur", .ipa = "ɡu.vɛʁ.nœʁ" },
    .{ .word = "guerre", .ipa = "ɡɛʁ" },
    .{ .word = "jour", .ipa = "ʒuʁ" },
    .{ .word = "kilomètre", .ipa = "ki.lɔ.mɛtʁ" },
    .{ .word = "kilomètres", .ipa = "ki.lɔ.mɛtʁ" },
    .{ .word = "la", .ipa = "la" },
    .{ .word = "le", .ipa = "lə" },
    .{ .word = "les", .ipa = "le" },
    .{ .word = "leur", .ipa = "lœʁ" },
    .{ .word = "message", .ipa = "mɛ.saʒ" },
    .{ .word = "miel", .ipa = "mjɛl" },
    .{ .word = "mille", .ipa = "mil" },
    .{ .word = "million", .ipa = "mi.ljɔ̃" },
    .{ .word = "millions", .ipa = "mi.ljɔ̃" },
    .{ .word = "mis", .ipa = "mi" },
    .{ .word = "mission", .ipa = "mi.sjɔ̃" },
    .{ .word = "moins", .ipa = "mwɛ̃" },
    .{ .word = "navire", .ipa = "na.viʁ" },
    .{ .word = "notre", .ipa = "nɔtʁ" },
    .{ .word = "nous", .ipa = "nu" },
    .{ .word = "objectif", .ipa = "ɔb.ʒɛk.tif" },
    .{ .word = "or", .ipa = "ɔʁ" },
    .{ .word = "ordre", .ipa = "ɔʁdʁ" },
    .{ .word = "ou", .ipa = "u" },
    .{ .word = "pain", .ipa = "pɛ̃" },
    .{ .word = "paix", .ipa = "pɛ" },
    .{ .word = "par", .ipa = "paʁ" },
    .{ .word = "pas", .ipa = "pa" },
    .{ .word = "pierre", .ipa = "pjɛʁ" },
    .{ .word = "plus", .ipa = "ply" },
    .{ .word = "port", .ipa = "pɔʁ" },
    .{ .word = "pour", .ipa = "puʁ" },
    .{ .word = "prêt", .ipa = "pʁɛ" },
    .{ .word = "prêtre", .ipa = "pʁɛtʁ" },
    .{ .word = "romains", .ipa = "ʁɔ.mɛ̃" },
    .{ .word = "sans", .ipa = "sɑ̃" },
    .{ .word = "soldats", .ipa = "sɔl.da" },
    .{ .word = "sont", .ipa = "sɔ̃" },
    .{ .word = "sous", .ipa = "su" },
    .{ .word = "sur", .ipa = "syʁ" },
    .{ .word = "temple", .ipa = "tɑ̃pl" },
    .{ .word = "territoire", .ipa = "tɛ.ʁi.twaʁ" },
    .{ .word = "tour", .ipa = "tuʁ" },
    .{ .word = "tous", .ipa = "tus" },
    .{ .word = "tout", .ipa = "tu" },
    .{ .word = "un", .ipa = "œ̃" },
    .{ .word = "une", .ipa = "yn" },
    .{ .word = "victoire", .ipa = "vik.twaʁ" },
    .{ .word = "vin", .ipa = "vɛ̃" },
    .{ .word = "votre", .ipa = "vɔtʁ" },
    .{ .word = "vous", .ipa = "vu" },
    .{ .word = "égyptiens", .ipa = "e.ʒip.sjɛ̃" },
    .{ .word = "être", .ipa = "ɛtʁ" },
};

/// Mutable override lexicon loaded from JSON or built programmatically.
pub const Lexicon = struct {
    allocator: std.mem.Allocator,
    en: std.StringHashMap([]u8),
    de: std.StringHashMap([]u8),
    fr: std.StringHashMap([]u8),
    zlex_bytes: ?[]const u8 = null,
    zlex_locale: Locale = .en,
    zlex_owned: bool = false,

    pub fn init(allocator: std.mem.Allocator) Lexicon {
        return .{
            .allocator = allocator,
            .en = std.StringHashMap([]u8).init(allocator),
            .de = std.StringHashMap([]u8).init(allocator),
            .fr = std.StringHashMap([]u8).init(allocator),
        };
    }

    pub fn deinit(self: *Lexicon) void {
        freeMap(&self.en, self.allocator);
        freeMap(&self.de, self.allocator);
        freeMap(&self.fr, self.allocator);
        if (self.zlex_owned) {
            if (self.zlex_bytes) |b| self.allocator.free(@constCast(b));
        }
        self.* = undefined;
    }

    fn freeMap(m: *std.StringHashMap([]u8), a: std.mem.Allocator) void {
        var it = m.iterator();
        while (it.next()) |kv| {
            a.free(@constCast(kv.key_ptr.*));
            a.free(kv.value_ptr.*);
        }
        m.deinit();
    }

    fn mapFor(self: *Lexicon, locale: Locale) *std.StringHashMap([]u8) {
        return switch (locale) {
            .en => &self.en,
            .de => &self.de,
            .fr => &self.fr,
        };
    }

    fn mapForConst(self: *const Lexicon, locale: Locale) *const std.StringHashMap([]u8) {
        return switch (locale) {
            .en => &self.en,
            .de => &self.de,
            .fr => &self.fr,
        };
    }

    pub fn put(self: *Lexicon, locale: Locale, word: []const u8, ipa: []const u8) !void {
        const lower = try asciiLowerAlloc(self.allocator, word);
        errdefer self.allocator.free(lower);
        const val = try self.allocator.dupe(u8, ipa);
        errdefer self.allocator.free(val);

        const m = self.mapFor(locale);
        if (m.fetchRemove(lower)) |old| {
            self.allocator.free(@constCast(old.key));
            self.allocator.free(old.value);
        }
        try m.put(lower, val);
    }

    pub fn remove(self: *Lexicon, locale: Locale, word: []const u8) bool {
        const lower = asciiLowerAlloc(self.allocator, word) catch return false;
        defer self.allocator.free(lower);
        if (self.mapFor(locale).fetchRemove(lower)) |old| {
            self.allocator.free(@constCast(old.key));
            self.allocator.free(old.value);
            return true;
        }
        return false;
    }

    pub fn count(self: *const Lexicon, locale: Locale) usize {
        return self.mapForConst(locale).count();
    }

    /// Load either flat `{ "word": "ipa" }` (for `default_locale`) or nested
    /// `{ "en": { ... }, "de": { ... }, "fr": { ... } }` JSON lexicon.
    pub fn loadJson(self: *Lexicon, json_bytes: []const u8, default_locale: Locale) !void {
        const parsed = std.json.parseFromSlice(std.json.Value, self.allocator, json_bytes, .{}) catch return error.InvalidLexicon;
        defer parsed.deinit();
        if (parsed.value != .object) return error.InvalidLexicon;
        var it = parsed.value.object.iterator();
        while (it.next()) |kv| {
            switch (kv.value_ptr.*) {
                .string => |ipa| try self.put(default_locale, kv.key_ptr.*, ipa),
                .object => |sub| {
                    const loc = Locale.parse(kv.key_ptr.*);
                    var sit = sub.iterator();
                    while (sit.next()) |skv| {
                        if (skv.value_ptr.* == .string) {
                            try self.put(loc, skv.key_ptr.*, skv.value_ptr.string);
                        }
                    }
                },
                else => {},
            }
        }
    }

    /// Attach an integrity-checked `.zlex` binary dictionary (validates Wyhash once on attach).
    pub fn attachZlex(self: *Lexicon, bytes: []const u8, take_ownership: bool) !void {
        if (!ZlexReader.validate(bytes)) return error.InvalidLexicon;
        if (self.zlex_owned) {
            if (self.zlex_bytes) |old| self.allocator.free(@constCast(old));
        }
        self.zlex_bytes = bytes;
        self.zlex_locale = ZlexReader.locale(bytes) orelse .en;
        self.zlex_owned = take_ownership;
    }

    /// Lookup order: user/game override -> attached `.zlex` binary dictionary (locale-matched) -> embedded core table.
    pub fn lookup(self: *const Lexicon, locale: Locale, lower_word: []const u8) ?[]const u8 {
        if (self.mapForConst(locale).get(lower_word)) |v| return v;
        if (self.zlex_bytes) |zb| {
            if (self.zlex_locale == locale) {
                if (ZlexReader.lookupUnchecked(zb, lower_word)) |v| return v;
            }
        }
        return lookupCore(locale, lower_word);
    }
};

/// O(log N) binary search over sorted core EN/DE/FR pronunciation tables.
pub fn lookupCore(locale: Locale, lower_word: []const u8) ?[]const u8 {
    const table: []const Entry = switch (locale) {
        .en => &core_en,
        .de => &core_de,
        .fr => &core_fr,
    };
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        switch (std.mem.order(u8, lower_word, table[mid].word)) {
            .eq => return table[mid].ipa,
            .lt => hi = mid,
            .gt => lo = mid + 1,
        }
    }
    return null;
}

/// Lowercase ASCII plus UTF-8 Latin-1 / French `Œ` uppercase letters (`Ä/Ö/Ü/É/È/Ê/À/Â/Ô/Ù/Û/Î/Ç/Œ`)
/// in a single linear pass with exact byte length preservation.
pub fn asciiLowerAlloc(allocator: std.mem.Allocator, s: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, s.len);
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (c == 0xC3 and i + 1 < s.len) {
            const b = s[i + 1];
            // U+00C0..U+00DE (except U+00D7 multiplication sign) -> U+00E0..U+00FE
            out[i] = 0xC3;
            out[i + 1] = if (b >= 0x80 and b <= 0x9E and b != 0x97) b + 0x20 else b;
            i += 2;
            continue;
        }
        if (c == 0xC5 and i + 1 < s.len and s[i + 1] == 0x92) {
            // U+0152 'Œ' -> U+0153 'œ'
            out[i] = 0xC5;
            out[i + 1] = 0x93;
            i += 2;
            continue;
        }
        out[i] = std.ascii.toLower(c);
        i += 1;
    }
    return out;
}

/// Compact `.zlex` binary dictionary builder & zero-allocation O(log N) reader.
/// Format:
///   [0..4]   magic "ZLEX"
///   [4..6]   version u16 = 1
///   [6..8]   flags u16 = 0
///   [8..16]  locale [8]u8
///   [16..20] entry_count u32
///   [20..24] reserved u32 = 0
///   [24..32] table_offset u64 (array of `[entry_count]` structs `{ key_off:u32, key_len:u16, ipa_len:u16, ipa_off:u32 }`)
///   [32..40] strings_offset u64
///   [40..48] payload_hash u64 (Wyhash of bytes 48..EOF)
pub const ZlexReader = struct {
    pub const header_size: usize = 48;
    pub const rec_size: usize = 12;

    pub fn validate(bytes: []const u8) bool {
        if (bytes.len < header_size) return false;
        if (!std.mem.eql(u8, bytes[0..4], &ZLEX_MAGIC)) return false;
        const ver = std.mem.readInt(u16, bytes[4..6], .little);
        if (ver != 1) return false;
        const expected_hash = std.mem.readInt(u64, bytes[40..48], .little);
        const actual_hash = std.hash.Wyhash.hash(0x5a4c_4558, bytes[header_size..]);
        if (expected_hash != actual_hash) return false;
        const count = std.mem.readInt(u32, bytes[16..20], .little);
        const table_off = std.mem.readInt(u64, bytes[24..32], .little);
        const str_off = std.mem.readInt(u64, bytes[32..40], .little);
        const table_bytes = @as(u64, count) * rec_size;
        return table_off >= header_size and
            str_off <= bytes.len and
            table_off <= str_off and
            table_bytes <= str_off - table_off;
    }

    pub fn entryCount(bytes: []const u8) ?u32 {
        if (!validate(bytes)) return null;
        return std.mem.readInt(u32, bytes[16..20], .little);
    }

    pub fn locale(bytes: []const u8) ?Locale {
        if (!validate(bytes)) return null;
        const raw = std.mem.sliceTo(bytes[8..16], 0);
        return Locale.parse(raw);
    }

    pub fn lookup(bytes: []const u8, lower_key: []const u8) ?[]const u8 {
        if (!validate(bytes)) return null;
        return lookupUnchecked(bytes, lower_key);
    }

    /// Fast O(log N) binary-search lookup assuming `validate(bytes)` already passed on load/attach.
    pub fn lookupUnchecked(bytes: []const u8, lower_key: []const u8) ?[]const u8 {
        if (bytes.len < header_size) return null;
        const count: usize = std.mem.readInt(u32, bytes[16..20], .little);
        const table_off_u64 = std.mem.readInt(u64, bytes[24..32], .little);
        const str_off_u64 = std.mem.readInt(u64, bytes[32..40], .little);
        if (count == 0 or table_off_u64 < header_size or str_off_u64 > bytes.len or table_off_u64 > str_off_u64) return null;
        const table_off: usize = @intCast(table_off_u64);
        const str_off: usize = @intCast(str_off_u64);
        if (@as(u64, count) * rec_size > str_off_u64 - table_off_u64) return null;
        const str_len = bytes.len - str_off;

        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const rec = bytes[table_off + mid * rec_size ..][0..rec_size];
            const k_off: usize = std.mem.readInt(u32, rec[0..4], .little);
            const k_len: usize = std.mem.readInt(u16, rec[4..6], .little);
            const ipa_len: usize = std.mem.readInt(u16, rec[6..8], .little);
            const ipa_off: usize = std.mem.readInt(u32, rec[8..12], .little);
            if (k_off > str_len or k_len > str_len - k_off) return null;
            if (ipa_off > str_len or ipa_len > str_len - ipa_off) return null;
            const k = bytes[str_off + k_off .. str_off + k_off + k_len];
            switch (std.mem.order(u8, lower_key, k)) {
                .eq => return bytes[str_off + ipa_off .. str_off + ipa_off + ipa_len],
                .lt => hi = mid,
                .gt => lo = mid + 1,
            }
        }
        return null;
    }

    pub fn build(allocator: std.mem.Allocator, loc: Locale, entries: []const Entry) ![]u8 {
        const sorted = try allocator.dupe(Entry, entries);
        defer allocator.free(sorted);
        std.mem.sort(Entry, sorted, {}, struct {
            fn lt(_: void, a: Entry, b: Entry) bool {
                return std.mem.lessThan(u8, a.word, b.word);
            }
        }.lt);
        // Deduplicate identical keys in place (last write wins) for clean binary search
        var unique_len: usize = 0;
        for (sorted) |e| {
            if (unique_len > 0 and std.mem.eql(u8, sorted[unique_len - 1].word, e.word)) {
                sorted[unique_len - 1] = e;
            } else {
                sorted[unique_len] = e;
                unique_len += 1;
            }
        }
        const unique = sorted[0..unique_len];

        var strings: std.ArrayList(u8) = .empty;
        defer strings.deinit(allocator);
        var recs = try allocator.alloc([rec_size]u8, unique.len);
        defer allocator.free(recs);

        for (unique, 0..) |e, i| {
            const k_off: u32 = @intCast(strings.items.len);
            try strings.appendSlice(allocator, e.word);
            const ipa_off: u32 = @intCast(strings.items.len);
            try strings.appendSlice(allocator, e.ipa);
            std.mem.writeInt(u32, recs[i][0..4], k_off, .little);
            std.mem.writeInt(u16, recs[i][4..6], @intCast(e.word.len), .little);
            std.mem.writeInt(u16, recs[i][6..8], @intCast(e.ipa.len), .little);
            std.mem.writeInt(u32, recs[i][8..12], ipa_off, .little);
        }

        const table_off: usize = header_size;
        const str_off: usize = table_off + unique.len * rec_size;
        const total: usize = str_off + strings.items.len;
        const out = try allocator.alloc(u8, total);
        @memset(out[0..header_size], 0);
        @memcpy(out[0..4], &ZLEX_MAGIC);
        std.mem.writeInt(u16, out[4..6], 1, .little);
        const loc_s = loc.code();
        @memcpy(out[8 .. 8 + loc_s.len], loc_s);
        std.mem.writeInt(u32, out[16..20], @intCast(unique.len), .little);
        std.mem.writeInt(u64, out[24..32], table_off, .little);
        std.mem.writeInt(u64, out[32..40], str_off, .little);
        for (recs, 0..) |r, i| @memcpy(out[table_off + i * rec_size ..][0..rec_size], &r);
        @memcpy(out[str_off..], strings.items);
        const h = std.hash.Wyhash.hash(0x5a4c_4558, out[header_size..]);
        std.mem.writeInt(u64, out[40..48], h, .little);
        return out;
    }
};

test "ZlexReader build and binary-search lookup round-trip" {
    const a = std.testing.allocator;
    const blob = try ZlexReader.build(a, .en, &.{
        .{ .word = "zephyr", .ipa = "ˈzɛfəɹ" },
        .{ .word = "amphora", .ipa = "ˈæmfəɹə" },
        .{ .word = "latium", .ipa = "ˈleɪʃəm" },
        .{ .word = "zephyr", .ipa = "ˈzɛfəɹ" },
    });
    defer a.free(blob);
    try std.testing.expect(ZlexReader.validate(blob));
    try std.testing.expectEqual(@as(?u32, 3), ZlexReader.entryCount(blob));
    try std.testing.expectEqual(@as(?Locale, .en), ZlexReader.locale(blob));
    try std.testing.expectEqualStrings("ˈleɪʃəm", ZlexReader.lookup(blob, "latium").?);
    try std.testing.expectEqualStrings("ˈæmfəɹə", ZlexReader.lookup(blob, "amphora").?);
    try std.testing.expect(ZlexReader.lookup(blob, "missing") == null);

    var lex = Lexicon.init(a);
    defer lex.deinit();
    try lex.attachZlex(blob, false);
    try std.testing.expectEqualStrings("ˈzɛfəɹ", lex.lookup(.en, "zephyr").?);
    // Attached English .zlex must not bleed into German lookups
    try std.testing.expect(lex.lookup(.de, "zephyr") == null);
    try lex.put(.en, "mybrand", "maɪˈbɹænd");
    try std.testing.expectEqual(@as(usize, 1), lex.count(.en));
    try std.testing.expect(lex.remove(.en, "MyBrand"));
    try std.testing.expectEqual(@as(usize, 0), lex.count(.en));

    // UTF-8 Latin-1 case folding for German/French capitalized words
    const low_de = try asciiLowerAlloc(a, "Über-Öl-Ärger");
    defer a.free(low_de);
    try std.testing.expectEqualStrings("über-öl-ärger", low_de);
    const low_fr = try asciiLowerAlloc(a, "Égyptiens-Œuvre-Ça");
    defer a.free(low_fr);
    try std.testing.expectEqualStrings("égyptiens-œuvre-ça", low_fr);

    // Verify core tables are strictly sorted with zero duplicates and resolve via O(log N) binary search
    inline for (.{
        .{ Locale.en, &core_en },
        .{ Locale.de, &core_de },
        .{ Locale.fr, &core_fr },
    }) |pair| {
        const loc = pair[0];
        const tbl = pair[1];
        for (tbl, 0..) |e, idx| {
            if (idx > 0) try std.testing.expect(std.mem.lessThan(u8, tbl[idx - 1].word, e.word));
            try std.testing.expectEqualStrings(e.ipa, lookupCore(loc, e.word).?);
        }
    }
}

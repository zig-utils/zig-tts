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
    // Function words & irregulars
    .{ .word = "the", .ipa = "ðə" },
    .{ .word = "of", .ipa = "ʌv" },
    .{ .word = "to", .ipa = "tuː" },
    .{ .word = "and", .ipa = "ænd" },
    .{ .word = "a", .ipa = "ə" },
    .{ .word = "an", .ipa = "æn" },
    .{ .word = "in", .ipa = "ɪn" },
    .{ .word = "is", .ipa = "ɪz" },
    .{ .word = "it", .ipa = "ɪt" },
    .{ .word = "its", .ipa = "ɪts" },
    .{ .word = "you", .ipa = "juː" },
    .{ .word = "your", .ipa = "jɔːɹ" },
    .{ .word = "yours", .ipa = "jɔːɹz" },
    .{ .word = "are", .ipa = "ɑːɹ" },
    .{ .word = "for", .ipa = "fɔːɹ" },
    .{ .word = "with", .ipa = "wɪð" },
    .{ .word = "without", .ipa = "wɪˈðaʊt" },
    .{ .word = "from", .ipa = "fɹʌm" },
    .{ .word = "by", .ipa = "baɪ" },
    .{ .word = "this", .ipa = "ðɪs" },
    .{ .word = "that", .ipa = "ðæt" },
    .{ .word = "these", .ipa = "ðiːz" },
    .{ .word = "those", .ipa = "ðoʊz" },
    .{ .word = "they", .ipa = "ðeɪ" },
    .{ .word = "them", .ipa = "ðɛm" },
    .{ .word = "their", .ipa = "ðɛɹ" },
    .{ .word = "there", .ipa = "ðɛɹ" },
    .{ .word = "here", .ipa = "hɪɹ" },
    .{ .word = "where", .ipa = "wɛɹ" },
    .{ .word = "who", .ipa = "huː" },
    .{ .word = "whom", .ipa = "huːm" },
    .{ .word = "whose", .ipa = "huːz" },
    .{ .word = "what", .ipa = "wʌt" },
    .{ .word = "when", .ipa = "wɛn" },
    .{ .word = "why", .ipa = "waɪ" },
    .{ .word = "how", .ipa = "haʊ" },
    .{ .word = "which", .ipa = "wɪtʃ" },
    .{ .word = "one", .ipa = "wʌn" },
    .{ .word = "once", .ipa = "wʌns" },
    .{ .word = "two", .ipa = "tuː" },
    .{ .word = "three", .ipa = "θɹiː" },
    .{ .word = "four", .ipa = "fɔːɹ" },
    .{ .word = "five", .ipa = "faɪv" },
    .{ .word = "six", .ipa = "sɪks" },
    .{ .word = "seven", .ipa = "ˈsɛvən" },
    .{ .word = "eight", .ipa = "eɪt" },
    .{ .word = "nine", .ipa = "naɪn" },
    .{ .word = "ten", .ipa = "tɛn" },
    .{ .word = "hundred", .ipa = "ˈhʌndɹəd" },
    .{ .word = "thousand", .ipa = "ˈθaʊzənd" },
    .{ .word = "first", .ipa = "fɜːɹst" },
    .{ .word = "second", .ipa = "ˈsɛkənd" },
    .{ .word = "third", .ipa = "θɜːɹd" },
    .{ .word = "fourth", .ipa = "fɔːɹθ" },
    .{ .word = "fifth", .ipa = "fɪfθ" },
    .{ .word = "sixth", .ipa = "sɪksθ" },
    .{ .word = "seventh", .ipa = "ˈsɛvənθ" },
    .{ .word = "eighth", .ipa = "eɪtθ" },
    .{ .word = "ninth", .ipa = "naɪnθ" },
    .{ .word = "tenth", .ipa = "tɛnθ" },
    .{ .word = "eleventh", .ipa = "ɪˈlɛvənθ" },
    .{ .word = "twelfth", .ipa = "twɛlfθ" },
    .{ .word = "twentieth", .ipa = "ˈtwɛntiəθ" },
    .{ .word = "hundredth", .ipa = "ˈhʌndɹədθ" },
    .{ .word = "dollar", .ipa = "ˈdɑːləɹ" },
    .{ .word = "dollars", .ipa = "ˈdɑːləɹz" },
    .{ .word = "euro", .ipa = "ˈjʊəɹoʊ" },
    .{ .word = "euros", .ipa = "ˈjʊəɹoʊz" },
    .{ .word = "pound", .ipa = "paʊnd" },
    .{ .word = "pounds", .ipa = "paʊndz" },
    .{ .word = "cent", .ipa = "sɛnt" },
    .{ .word = "cents", .ipa = "sɛnts" },
    .{ .word = "percent", .ipa = "pəɹˈsɛnt" },
    .{ .word = "point", .ipa = "pɔɪnt" },
    .{ .word = "o'clock", .ipa = "əˈklɑːk" },
    .{ .word = "oh", .ipa = "oʊ" },
    // Contractions
    .{ .word = "don't", .ipa = "doʊnt" },
    .{ .word = "can't", .ipa = "kænt" },
    .{ .word = "won't", .ipa = "woʊnt" },
    .{ .word = "i'm", .ipa = "aɪm" },
    .{ .word = "i've", .ipa = "aɪv" },
    .{ .word = "i'll", .ipa = "aɪl" },
    .{ .word = "i'd", .ipa = "aɪd" },
    .{ .word = "you're", .ipa = "jʊɹ" },
    .{ .word = "you've", .ipa = "juːv" },
    .{ .word = "you'll", .ipa = "juːl" },
    .{ .word = "we're", .ipa = "wɪɹ" },
    .{ .word = "we've", .ipa = "wiːv" },
    .{ .word = "we'll", .ipa = "wiːl" },
    .{ .word = "they're", .ipa = "ðɛɹ" },
    .{ .word = "they've", .ipa = "ðeɪv" },
    .{ .word = "they'll", .ipa = "ðeɪl" },
    .{ .word = "it's", .ipa = "ɪts" },
    .{ .word = "that's", .ipa = "ðæts" },
    .{ .word = "there's", .ipa = "ðɛɹz" },
    .{ .word = "what's", .ipa = "wʌts" },
    .{ .word = "who's", .ipa = "huːz" },
    .{ .word = "let's", .ipa = "lɛts" },
    .{ .word = "isn't", .ipa = "ˈɪzənt" },
    .{ .word = "aren't", .ipa = "ɑːɹnt" },
    .{ .word = "wasn't", .ipa = "ˈwʌzənt" },
    .{ .word = "weren't", .ipa = "wɜːɹnt" },
    .{ .word = "haven't", .ipa = "ˈhævənt" },
    .{ .word = "hasn't", .ipa = "ˈhæzənt" },
    .{ .word = "hadn't", .ipa = "ˈhædənt" },
    .{ .word = "doesn't", .ipa = "ˈdʌzənt" },
    .{ .word = "didn't", .ipa = "ˈdɪdənt" },
    .{ .word = "wouldn't", .ipa = "ˈwʊdənt" },
    .{ .word = "couldn't", .ipa = "ˈkʊdənt" },
    .{ .word = "shouldn't", .ipa = "ˈʃʊdənt" },
    .{ .word = "have", .ipa = "hæv" },
    .{ .word = "has", .ipa = "hæz" },
    .{ .word = "had", .ipa = "hæd" },
    .{ .word = "was", .ipa = "wʌz" },
    .{ .word = "were", .ipa = "wɜːɹ" },
    .{ .word = "been", .ipa = "bɪn" },
    .{ .word = "being", .ipa = "ˈbiːɪŋ" },
    .{ .word = "be", .ipa = "biː" },
    .{ .word = "do", .ipa = "duː" },
    .{ .word = "does", .ipa = "dʌz" },
    .{ .word = "done", .ipa = "dʌn" },
    .{ .word = "did", .ipa = "dɪd" },
    .{ .word = "will", .ipa = "wɪl" },
    .{ .word = "would", .ipa = "wʊd" },
    .{ .word = "could", .ipa = "kʊd" },
    .{ .word = "should", .ipa = "ʃʊd" },
    .{ .word = "shall", .ipa = "ʃæl" },
    .{ .word = "can", .ipa = "kæn" },
    .{ .word = "cannot", .ipa = "ˈkænɑːt" },
    .{ .word = "must", .ipa = "mʌst" },
    .{ .word = "may", .ipa = "meɪ" },
    .{ .word = "might", .ipa = "maɪt" },
    .{ .word = "we", .ipa = "wiː" },
    .{ .word = "us", .ipa = "ʌs" },
    .{ .word = "our", .ipa = "aʊəɹ" },
    .{ .word = "ours", .ipa = "aʊəɹz" },
    .{ .word = "he", .ipa = "hiː" },
    .{ .word = "him", .ipa = "hɪm" },
    .{ .word = "his", .ipa = "hɪz" },
    .{ .word = "she", .ipa = "ʃiː" },
    .{ .word = "her", .ipa = "hɜːɹ" },
    .{ .word = "hers", .ipa = "hɜːɹz" },
    .{ .word = "i", .ipa = "aɪ" },
    .{ .word = "me", .ipa = "miː" },
    .{ .word = "my", .ipa = "maɪ" },
    .{ .word = "mine", .ipa = "maɪn" },
    .{ .word = "all", .ipa = "ɔːl" },
    .{ .word = "any", .ipa = "ˈɛni" },
    .{ .word = "many", .ipa = "ˈmɛni" },
    .{ .word = "some", .ipa = "sʌm" },
    .{ .word = "other", .ipa = "ˈʌðəɹ" },
    .{ .word = "another", .ipa = "əˈnʌðəɹ" },
    .{ .word = "every", .ipa = "ˈɛvɹi" },
    .{ .word = "only", .ipa = "ˈoʊnli" },
    .{ .word = "very", .ipa = "ˈvɛɹi" },
    .{ .word = "more", .ipa = "mɔːɹ" },
    .{ .word = "most", .ipa = "moʊst" },
    .{ .word = "much", .ipa = "mʌtʃ" },
    .{ .word = "such", .ipa = "sʌtʃ" },
    .{ .word = "over", .ipa = "ˈoʊvəɹ" },
    .{ .word = "into", .ipa = "ˈɪntuː" },
    .{ .word = "onto", .ipa = "ˈɑːntuː" },
    .{ .word = "upon", .ipa = "əˈpɑːn" },
    .{ .word = "about", .ipa = "əˈbaʊt" },
    .{ .word = "above", .ipa = "əˈbʌv" },
    .{ .word = "below", .ipa = "bɪˈloʊ" },
    .{ .word = "between", .ipa = "bɪˈtwiːn" },
    .{ .word = "before", .ipa = "bɪˈfɔːɹ" },
    .{ .word = "after", .ipa = "ˈæftəɹ" },
    .{ .word = "again", .ipa = "əˈɡɛn" },
    .{ .word = "against", .ipa = "əˈɡɛnst" },
    .{ .word = "always", .ipa = "ˈɔːlweɪz" },
    .{ .word = "never", .ipa = "ˈnɛvəɹ" },
    .{ .word = "already", .ipa = "ɔːlˈɹɛdi" },
    .{ .word = "almost", .ipa = "ˈɔːlmoʊst" },
    .{ .word = "also", .ipa = "ˈɔːlsoʊ" },
    .{ .word = "even", .ipa = "ˈiːvən" },
    .{ .word = "not", .ipa = "nɑːt" },
    .{ .word = "no", .ipa = "noʊ" },
    .{ .word = "now", .ipa = "naʊ" },
    .{ .word = "know", .ipa = "noʊ" },
    .{ .word = "knew", .ipa = "nuː" },
    .{ .word = "known", .ipa = "noʊn" },
    .{ .word = "new", .ipa = "nuː" },
    .{ .word = "through", .ipa = "θɹuː" },
    .{ .word = "though", .ipa = "ðoʊ" },
    .{ .word = "thought", .ipa = "θɔːt" },
    .{ .word = "brought", .ipa = "bɹɔːt" },
    .{ .word = "fought", .ipa = "fɔːt" },
    .{ .word = "enough", .ipa = "ɪˈnʌf" },
    .{ .word = "tough", .ipa = "tʌf" },
    .{ .word = "rough", .ipa = "ɹʌf" },
    .{ .word = "laugh", .ipa = "læf" },
    .{ .word = "great", .ipa = "ɡɹeɪt" },
    .{ .word = "heart", .ipa = "hɑːɹt" },
    .{ .word = "earth", .ipa = "ɜːɹθ" },
    .{ .word = "world", .ipa = "wɜːɹld" },
    .{ .word = "word", .ipa = "wɜːɹd" },
    .{ .word = "work", .ipa = "wɜːɹk" },
    .{ .word = "water", .ipa = "ˈwɔːtəɹ" },
    .{ .word = "fire", .ipa = "ˈfaɪəɹ" },
    .{ .word = "light", .ipa = "laɪt" },
    .{ .word = "night", .ipa = "naɪt" },
    .{ .word = "right", .ipa = "ɹaɪt" },
    .{ .word = "sight", .ipa = "saɪt" },
    .{ .word = "high", .ipa = "haɪ" },
    .{ .word = "eye", .ipa = "aɪ" },
    .{ .word = "eyes", .ipa = "aɪz" },
    .{ .word = "people", .ipa = "ˈpiːpəl" },
    .{ .word = "voice", .ipa = "vɔɪs" },
    .{ .word = "voices", .ipa = "ˈvɔɪsɪz" },
    .{ .word = "blood", .ipa = "blʌd" },
    .{ .word = "flood", .ipa = "flʌd" },
    .{ .word = "come", .ipa = "kʌm" },
    .{ .word = "came", .ipa = "keɪm" },
    .{ .word = "give", .ipa = "ɡɪv" },
    .{ .word = "given", .ipa = "ˈɡɪvən" },
    .{ .word = "live", .ipa = "lɪv" },
    .{ .word = "love", .ipa = "lʌv" },
    .{ .word = "move", .ipa = "muːv" },
    .{ .word = "prove", .ipa = "pɹuːv" },
    .{ .word = "lose", .ipa = "luːz" },
    .{ .word = "lost", .ipa = "lɔːst" },
    .{ .word = "choose", .ipa = "tʃuːz" },
    .{ .word = "chosen", .ipa = "ˈtʃoʊzən" },
    .{ .word = "say", .ipa = "seɪ" },
    .{ .word = "says", .ipa = "sɛz" },
    .{ .word = "said", .ipa = "sɛd" },
    .{ .word = "go", .ipa = "ɡoʊ" },
    .{ .word = "goes", .ipa = "ɡoʊz" },
    .{ .word = "gone", .ipa = "ɡɔːn" },
    .{ .word = "hear", .ipa = "hɪɹ" },
    .{ .word = "heard", .ipa = "hɜːɹd" },
    .{ .word = "see", .ipa = "siː" },
    .{ .word = "saw", .ipa = "sɔː" },
    .{ .word = "seen", .ipa = "siːn" },
    .{ .word = "speak", .ipa = "spiːk" },
    .{ .word = "spoke", .ipa = "spoʊk" },
    .{ .word = "spoken", .ipa = "ˈspoʊkən" },
    .{ .word = "make", .ipa = "meɪk" },
    .{ .word = "made", .ipa = "meɪd" },
    .{ .word = "take", .ipa = "teɪk" },
    .{ .word = "taken", .ipa = "ˈteɪkən" },
    .{ .word = "stand", .ipa = "stænd" },
    .{ .word = "stood", .ipa = "stʊd" },
    .{ .word = "hold", .ipa = "hoʊld" },
    .{ .word = "held", .ipa = "hɛld" },
    .{ .word = "strike", .ipa = "stɹaɪk" },
    .{ .word = "struck", .ipa = "stɹʌk" },
    .{ .word = "rise", .ipa = "ɹaɪz" },
    .{ .word = "risen", .ipa = "ˈɹɪzən" },
    .{ .word = "raise", .ipa = "ɹeɪz" },
    .{ .word = "march", .ipa = "mɑːɹtʃ" },
    .{ .word = "ready", .ipa = "ˈɹɛdi" },
    .{ .word = "steady", .ipa = "ˈstɛdi" },
    .{ .word = "heavy", .ipa = "ˈhɛvi" },
    .{ .word = "head", .ipa = "hɛd" },
    .{ .word = "bread", .ipa = "bɹɛd" },
    .{ .word = "dead", .ipa = "dɛd" },
    .{ .word = "peace", .ipa = "piːs" },
    .{ .word = "war", .ipa = "wɔːɹ" },
    .{ .word = "warrior", .ipa = "ˈwɔːɹiəɹ" },
    .{ .word = "warriors", .ipa = "ˈwɔːɹiəɹz" },
    .{ .word = "enemy", .ipa = "ˈɛnəmi" },
    .{ .word = "enemies", .ipa = "ˈɛnəmiz" },
    .{ .word = "ally", .ipa = "ˈælaɪ" },
    .{ .word = "allies", .ipa = "ˈælaɪz" },
    .{ .word = "army", .ipa = "ˈɑːɹmi" },
    .{ .word = "armies", .ipa = "ˈɑːɹmiz" },
    .{ .word = "battle", .ipa = "ˈbætəl" },
    .{ .word = "castle", .ipa = "ˈkæsəl" },
    .{ .word = "tower", .ipa = "ˈtaʊəɹ" },
    .{ .word = "temple", .ipa = "ˈtɛmpəl" },
    .{ .word = "priest", .ipa = "pɹiːst" },
    .{ .word = "priests", .ipa = "pɹiːsts" },
    .{ .word = "oracle", .ipa = "ˈɔːɹəkəl" },
    .{ .word = "divine", .ipa = "dɪˈvaɪn" },
    .{ .word = "sacred", .ipa = "ˈseɪkɹɪd" },
    .{ .word = "blessing", .ipa = "ˈblɛsɪŋ" },
    .{ .word = "thunder", .ipa = "ˈθʌndəɹ" },
    .{ .word = "harvest", .ipa = "ˈhɑːɹvɪst" },
    .{ .word = "grain", .ipa = "ɡɹeɪn" },
    .{ .word = "flour", .ipa = "ˈflaʊəɹ" },
    .{ .word = "wine", .ipa = "waɪn" },
    .{ .word = "honey", .ipa = "ˈhʌni" },
    .{ .word = "mead", .ipa = "miːd" },
    .{ .word = "rice", .ipa = "ɹaɪs" },
    .{ .word = "fish", .ipa = "fɪʃ" },
    .{ .word = "meat", .ipa = "miːt" },
    .{ .word = "gold", .ipa = "ɡoʊld" },
    .{ .word = "stone", .ipa = "stoʊn" },
    .{ .word = "iron", .ipa = "ˈaɪəɹn" },
    .{ .word = "coal", .ipa = "koʊl" },
    .{ .word = "sulfur", .ipa = "ˈsʌlfəɹ" },
    .{ .word = "wood", .ipa = "wʊd" },
    .{ .word = "timber", .ipa = "ˈtɪmbəɹ" },
    .{ .word = "lumber", .ipa = "ˈlʌmbəɹ" },
    .{ .word = "planks", .ipa = "plæŋks" },
    .{ .word = "sword", .ipa = "sɔːɹd" },
    .{ .word = "swords", .ipa = "sɔːɹdz" },
    .{ .word = "swordsmen", .ipa = "ˈsɔːɹdzmən" },
    .{ .word = "spear", .ipa = "spɪɹ" },
    .{ .word = "spearmen", .ipa = "ˈspɪɹmən" },
    .{ .word = "archer", .ipa = "ˈɑːɹtʃəɹ" },
    .{ .word = "archers", .ipa = "ˈɑːɹtʃəɹz" },
    .{ .word = "bow", .ipa = "boʊ" },
    .{ .word = "arrow", .ipa = "ˈæɹoʊ" },
    .{ .word = "shield", .ipa = "ʃiːld" },
    .{ .word = "armor", .ipa = "ˈɑːɹməɹ" },
    .{ .word = "build", .ipa = "bɪld" },
    .{ .word = "built", .ipa = "bɪlt" },
    .{ .word = "builder", .ipa = "ˈbɪldəɹ" },
    .{ .word = "carrier", .ipa = "ˈkæɹiəɹ" },
    .{ .word = "pioneer", .ipa = "ˌpaɪəˈnɪɹ" },
    .{ .word = "thief", .ipa = "θiːf" },
    .{ .word = "thieves", .ipa = "θiːvz" },
    .{ .word = "ship", .ipa = "ʃɪp" },
    .{ .word = "harbor", .ipa = "ˈhɑːɹbəɹ" },
    .{ .word = "ferry", .ipa = "ˈfɛɹi" },
    .{ .word = "trade", .ipa = "tɹeɪd" },
    .{ .word = "market", .ipa = "ˈmɑːɹkɪt" },
    .{ .word = "storage", .ipa = "ˈstɔːɹɪdʒ" },
    .{ .word = "smelter", .ipa = "ˈsmɛltəɹ" },
    .{ .word = "foundry", .ipa = "ˈfaʊndɹi" },
    .{ .word = "bakery", .ipa = "ˈbeɪkəɹi" },
    .{ .word = "mill", .ipa = "mɪl" },
    .{ .word = "farm", .ipa = "fɑːɹm" },
    .{ .word = "residence", .ipa = "ˈɹɛzɪdəns" },
    .{ .word = "colony", .ipa = "ˈkɑːləni" },
    .{ .word = "soldier", .ipa = "ˈsoʊldʒəɹ" },
    .{ .word = "soldiers", .ipa = "ˈsoʊldʒəɹz" },
    .{ .word = "captain", .ipa = "ˈkæptɪn" },
    .{ .word = "general", .ipa = "ˈdʒɛnəɹəl" },
    .{ .word = "governor", .ipa = "ˈɡʌvəɹnəɹ" },
    .{ .word = "commander", .ipa = "kəˈmændəɹ" },
    .{ .word = "emperor", .ipa = "ˈɛmpəɹəɹ" },
    .{ .word = "empire", .ipa = "ˈɛmpaɪəɹ" },
    .{ .word = "kingdom", .ipa = "ˈkɪŋdəm" },
    .{ .word = "border", .ipa = "ˈbɔːɹdəɹ" },
    .{ .word = "frontier", .ipa = "fɹʌnˈtɪɹ" },
    .{ .word = "territory", .ipa = "ˈtɛɹɪtɔːɹi" },
    .{ .word = "victory", .ipa = "ˈvɪktəɹi" },
    .{ .word = "defeat", .ipa = "dɪˈfiːt" },
    .{ .word = "glory", .ipa = "ˈɡlɔːɹi" },
    .{ .word = "honor", .ipa = "ˈɑːnəɹ" },
    .{ .word = "honest", .ipa = "ˈɑːnɪst" },
    .{ .word = "attack", .ipa = "əˈtæk" },
    .{ .word = "defend", .ipa = "dɪˈfɛnd" },
    .{ .word = "defense", .ipa = "dɪˈfɛns" },
    .{ .word = "under", .ipa = "ˈʌndəɹ" },
    .{ .word = "treasury", .ipa = "ˈtɹɛʒəɹi" },
    .{ .word = "strength", .ipa = "stɹɛŋθ" },
    .{ .word = "power", .ipa = "ˈpaʊəɹ" },
    .{ .word = "guard", .ipa = "ɡɑːɹd" },
    .{ .word = "watch", .ipa = "wɑːtʃ" },
    .{ .word = "watchtower", .ipa = "ˈwɑːtʃˌtaʊəɹ" },
    .{ .word = "settlement", .ipa = "ˈsɛtəlmənt" },
    .{ .word = "settlers", .ipa = "ˈsɛtləɹz" },
    .{ .word = "objective", .ipa = "əbˈdʒɛktɪv" },
    .{ .word = "mission", .ipa = "ˈmɪʃən" },
    .{ .word = "campaign", .ipa = "kæmˈpeɪn" },
    .{ .word = "diplomatic", .ipa = "ˌdɪpləˈmætɪk" },
    .{ .word = "message", .ipa = "ˈmɛsɪdʒ" },
    .{ .word = "alert", .ipa = "əˈlɜːɹt" },
    .{ .word = "alerts", .ipa = "əˈlɜːɹts" },
    .{ .word = "warning", .ipa = "ˈwɔːɹnɪŋ" },
    .{ .word = "report", .ipa = "ɹɪˈpɔːɹt" },
    .{ .word = "order", .ipa = "ˈɔːɹdəɹ" },
    .{ .word = "orders", .ipa = "ˈɔːɹdəɹz" },
    .{ .word = "geologist", .ipa = "dʒiˈɑːlədʒɪst" },
    .{ .word = "barracks", .ipa = "ˈbæɹəks" },
    .{ .word = "sawmill", .ipa = "ˈsɔːmɪl" },
    .{ .word = "woodcutter", .ipa = "ˈwʊdˌkʌtəɹ" },
    .{ .word = "stonecutter", .ipa = "ˈstoʊnˌkʌtəɹ" },
    .{ .word = "chronicle", .ipa = "ˈkɹɑːnɪkəl" },
    .{ .word = "complete", .ipa = "kəmˈpliːt" },
    .{ .word = "completed", .ipa = "kəmˈpliːtɪd" },
    .{ .word = "updated", .ipa = "ʌpˈdeɪtɪd" },
    .{ .word = "enabled", .ipa = "ɪˈneɪbəld" },
    .{ .word = "disabled", .ipa = "dɪsˈeɪbəld" },
    .{ .word = "discovered", .ipa = "dɪˈskʌvəɹd" },
    .{ .word = "deposit", .ipa = "dɪˈpɑːzɪt" },
    .{ .word = "mountain", .ipa = "ˈmaʊntən" },
    .{ .word = "forest", .ipa = "ˈfɔːɹɪst" },
    .{ .word = "river", .ipa = "ˈɹɪvəɹ" },
    .{ .word = "island", .ipa = "ˈaɪlənd" },
    .{ .word = "desert", .ipa = "ˈdɛzəɹt" },
    .{ .word = "jungle", .ipa = "ˈdʒʌŋɡəl" },
    // Settlers III lore & factions
    .{ .word = "jupiter", .ipa = "ˈdʒuːpɪtəɹ" },
    .{ .word = "olympus", .ipa = "oʊˈlɪmpəs" },
    .{ .word = "horus", .ipa = "ˈhɔːɹəs" },
    .{ .word = "egypt", .ipa = "ˈiːdʒɪpt" },
    .{ .word = "egyptian", .ipa = "ɪˈdʒɪpʃən" },
    .{ .word = "egyptians", .ipa = "ɪˈdʒɪpʃənz" },
    .{ .word = "roman", .ipa = "ˈɹoʊmən" },
    .{ .word = "romans", .ipa = "ˈɹoʊmənz" },
    .{ .word = "rome", .ipa = "ɹoʊm" },
    .{ .word = "asian", .ipa = "ˈeɪʒən" },
    .{ .word = "asians", .ipa = "ˈeɪʒənz" },
    .{ .word = "amazon", .ipa = "ˈæməzɑːn" },
    .{ .word = "amazons", .ipa = "ˈæməzɑːnz" },
    .{ .word = "imhotep", .ipa = "ɪmˈhoʊtɛp" },
    .{ .word = "marcus", .ipa = "ˈmɑːɹkəs" },
    .{ .word = "lyra", .ipa = "ˈlaɪɹə" },
    .{ .word = "shen", .ipa = "ʃɛn" },
    .{ .word = "salve", .ipa = "ˈsalweɪ" },
    .{ .word = "latium", .ipa = "ˈleɪʃəm" },
    .{ .word = "falernian", .ipa = "fəˈlɜːɹniən" },
    .{ .word = "amphorae", .ipa = "ˈæmfəɹiː" },
    .{ .word = "apiary", .ipa = "ˈeɪpiˌɛɹi" },
    .{ .word = "apiaries", .ipa = "ˈeɪpiˌɛɹiz" },
    .{ .word = "kampfkraft", .ipa = "ˈkampfˌkʁaft" },
    .{ .word = "q'nqüra", .ipa = "kənˈkjʊəɹə" },
    .{ .word = "ch'ih-yu", .ipa = "tʃiː ˈjuː" },
};

pub const core_de = [_]Entry{
    .{ .word = "der", .ipa = "deːɐ̯" },
    .{ .word = "die", .ipa = "diː" },
    .{ .word = "das", .ipa = "das" },
    .{ .word = "ein", .ipa = "aɪn" },
    .{ .word = "eine", .ipa = "ˈaɪnə" },
    .{ .word = "und", .ipa = "ʊnt" },
    .{ .word = "oder", .ipa = "ˈoːdɐ" },
    .{ .word = "ist", .ipa = "ɪst" },
    .{ .word = "sind", .ipa = "zɪnt" },
    .{ .word = "wird", .ipa = "vɪʁt" },
    .{ .word = "werden", .ipa = "ˈveːɐ̯dən" },
    .{ .word = "wurde", .ipa = "ˈvʊʁdə" },
    .{ .word = "hat", .ipa = "hat" },
    .{ .word = "haben", .ipa = "ˈhaːbən" },
    .{ .word = "ihr", .ipa = "iːɐ̯" },
    .{ .word = "euer", .ipa = "ˈɔʏɐ" },
    .{ .word = "unser", .ipa = "ˈʊnzɐ" },
    .{ .word = "unsere", .ipa = "ˈʊnzəʁə" },
    .{ .word = "nicht", .ipa = "nɪçt" },
    .{ .word = "kein", .ipa = "kaɪn" },
    .{ .word = "für", .ipa = "fyːɐ̯" },
    .{ .word = "mit", .ipa = "mɪt" },
    .{ .word = "von", .ipa = "fɔn" },
    .{ .word = "auf", .ipa = "aʊf" },
    .{ .word = "aus", .ipa = "aʊs" },
    .{ .word = "bei", .ipa = "baɪ" },
    .{ .word = "nach", .ipa = "naːx" },
    .{ .word = "über", .ipa = "ˈyːbɐ" },
    .{ .word = "unter", .ipa = "ˈʊntɐ" },
    .{ .word = "sieg", .ipa = "ziːk" },
    .{ .word = "niederlage", .ipa = "ˈniːdɐˌlaːɡə" },
    .{ .word = "gebiet", .ipa = "ɡəˈbiːt" },
    .{ .word = "angegriffen", .ipa = "ˈanɡəˌɡʁɪfən" },
    .{ .word = "angriff", .ipa = "ˈanɡʁɪf" },
    .{ .word = "meldungen", .ipa = "ˈmɛldʊŋən" },
    .{ .word = "meldung", .ipa = "ˈmɛldʊŋ" },
    .{ .word = "siedlung", .ipa = "ˈziːdlʊŋ" },
    .{ .word = "siedler", .ipa = "ˈziːdlɐ" },
    .{ .word = "aktiviert", .ipa = "aktiˈviːɐ̯t" },
    .{ .word = "deaktiviert", .ipa = "deaktiˈviːɐ̯t" },
    .{ .word = "missionsziel", .ipa = "mɪˈsi̯oːnsˌtsiːl" },
    .{ .word = "mission", .ipa = "mɪˈsi̯oːn" },
    .{ .word = "ziel", .ipa = "tsiːl" },
    .{ .word = "aktualisiert", .ipa = "aktualiˈziːɐ̯t" },
    .{ .word = "diplomatische", .ipa = "diploˈmaːtɪʃə" },
    .{ .word = "nachricht", .ipa = "ˈnaːxʁɪçt" },
    .{ .word = "kampfkraft", .ipa = "ˈkampfˌkʁaft" },
    .{ .word = "kampf", .ipa = "kampf" },
    .{ .word = "kraft", .ipa = "kʁaft" },
    .{ .word = "gold", .ipa = "ɡɔlt" },
    .{ .word = "eisen", .ipa = "ˈaɪzən" },
    .{ .word = "kohle", .ipa = "ˈkoːlə" },
    .{ .word = "stein", .ipa = "ʃtaɪn" },
    .{ .word = "holz", .ipa = "hɔlts" },
    .{ .word = "mine", .ipa = "ˈmiːnə" },
    .{ .word = "turm", .ipa = "tʊʁm" },
    .{ .word = "burg", .ipa = "bʊʁk" },
    .{ .word = "wachturm", .ipa = "ˈvaxˌtʊʁm" },
    .{ .word = "kaserne", .ipa = "kaˈzɛʁnə" },
    .{ .word = "soldaten", .ipa = "zɔlˈdaːtən" },
    .{ .word = "schwert", .ipa = "ʃveːɐ̯t" },
    .{ .word = "bogen", .ipa = "ˈboːɡən" },
    .{ .word = "tempel", .ipa = "ˈtɛmpəl" },
    .{ .word = "priester", .ipa = "ˈpʁiːstɐ" },
    .{ .word = "geologe", .ipa = "ɡeoˈloːɡə" },
    .{ .word = "fertig", .ipa = "ˈfɛʁtɪç" },
    .{ .word = "bereit", .ipa = "bəˈʁaɪt" },
    .{ .word = "befehl", .ipa = "bəˈfeːl" },
    .{ .word = "feind", .ipa = "faɪnt" },
    .{ .word = "römer", .ipa = "ˈʁøːmɐ" },
    .{ .word = "ägypter", .ipa = "ɛˈɡʏptɐ" },
    .{ .word = "asiaten", .ipa = "aˈzi̯aːtən" },
    .{ .word = "amazonen", .ipa = "amaˈtsoːnən" },
    .{ .word = "schiff", .ipa = "ʃɪf" },
    .{ .word = "hafen", .ipa = "ˈhaːfən" },
    .{ .word = "haus", .ipa = "haʊs" },
    .{ .word = "hütte", .ipa = "ˈhʏtə" },
    .{ .word = "werk", .ipa = "vɛʁk" },
    .{ .word = "säge", .ipa = "ˈzɛːɡə" },
};

pub const core_fr = [_]Entry{
    .{ .word = "le", .ipa = "lə" },
    .{ .word = "la", .ipa = "la" },
    .{ .word = "les", .ipa = "le" },
    .{ .word = "un", .ipa = "œ̃" },
    .{ .word = "une", .ipa = "yn" },
    .{ .word = "des", .ipa = "de" },
    .{ .word = "du", .ipa = "dy" },
    .{ .word = "de", .ipa = "də" },
    .{ .word = "et", .ipa = "e" },
    .{ .word = "ou", .ipa = "u" },
    .{ .word = "en", .ipa = "ɑ̃" },
    .{ .word = "dans", .ipa = "dɑ̃" },
    .{ .word = "pour", .ipa = "puʁ" },
    .{ .word = "avec", .ipa = "a.vɛk" },
    .{ .word = "sans", .ipa = "sɑ̃" },
    .{ .word = "sur", .ipa = "syʁ" },
    .{ .word = "sous", .ipa = "su" },
    .{ .word = "par", .ipa = "paʁ" },
    .{ .word = "est", .ipa = "ɛ" },
    .{ .word = "sont", .ipa = "sɔ̃" },
    .{ .word = "être", .ipa = "ɛtʁ" },
    .{ .word = "avoir", .ipa = "a.vwaʁ" },
    .{ .word = "nous", .ipa = "nu" },
    .{ .word = "vous", .ipa = "vu" },
    .{ .word = "votre", .ipa = "vɔtʁ" },
    .{ .word = "notre", .ipa = "nɔtʁ" },
    .{ .word = "leur", .ipa = "lœʁ" },
    .{ .word = "pas", .ipa = "pa" },
    .{ .word = "plus", .ipa = "ply" },
    .{ .word = "tout", .ipa = "tu" },
    .{ .word = "tous", .ipa = "tus" },
    .{ .word = "victoire", .ipa = "vik.twaʁ" },
    .{ .word = "défaite", .ipa = "de.fɛt" },
    .{ .word = "territoire", .ipa = "tɛ.ʁi.twaʁ" },
    .{ .word = "attaqué", .ipa = "a.ta.ke" },
    .{ .word = "attaque", .ipa = "a.tak" },
    .{ .word = "alertes", .ipa = "a.lɛʁt" },
    .{ .word = "alerte", .ipa = "a.lɛʁt" },
    .{ .word = "colonie", .ipa = "kɔ.lɔ.ni" },
    .{ .word = "activées", .ipa = "ak.ti.ve" },
    .{ .word = "activé", .ipa = "ak.ti.ve" },
    .{ .word = "objectif", .ipa = "ɔb.ʒɛk.tif" },
    .{ .word = "mission", .ipa = "mi.sjɔ̃" },
    .{ .word = "mis", .ipa = "mi" },
    .{ .word = "jour", .ipa = "ʒuʁ" },
    .{ .word = "message", .ipa = "mɛ.saʒ" },
    .{ .word = "diplomatique", .ipa = "di.plɔ.ma.tik" },
    .{ .word = "soldats", .ipa = "sɔl.da" },
    .{ .word = "guerre", .ipa = "ɡɛʁ" },
    .{ .word = "paix", .ipa = "pɛ" },
    .{ .word = "bataille", .ipa = "ba.taj" },
    .{ .word = "ennemi", .ipa = "ɛn.mi" },
    .{ .word = "allié", .ipa = "a.lje" },
    .{ .word = "tour", .ipa = "tuʁ" },
    .{ .word = "château", .ipa = "ʃɑ.to" },
    .{ .word = "temple", .ipa = "tɑ̃pl" },
    .{ .word = "prêtre", .ipa = "pʁɛtʁ" },
    .{ .word = "or", .ipa = "ɔʁ" },
    .{ .word = "fer", .ipa = "fɛʁ" },
    .{ .word = "pierre", .ipa = "pjɛʁ" },
    .{ .word = "bois", .ipa = "bwa" },
    .{ .word = "charbon", .ipa = "ʃaʁ.bɔ̃" },
    .{ .word = "pain", .ipa = "pɛ̃" },
    .{ .word = "vin", .ipa = "vɛ̃" },
    .{ .word = "miel", .ipa = "mjɛl" },
    .{ .word = "navire", .ipa = "na.viʁ" },
    .{ .word = "port", .ipa = "pɔʁ" },
    .{ .word = "prêt", .ipa = "pʁɛ" },
    .{ .word = "ordre", .ipa = "ɔʁdʁ" },
    .{ .word = "gouverneur", .ipa = "ɡu.vɛʁ.nœʁ" },
    .{ .word = "romains", .ipa = "ʁɔ.mɛ̃" },
    .{ .word = "égyptiens", .ipa = "e.ʒip.sjɛ̃" },
    .{ .word = "asiatiques", .ipa = "a.zja.tik" },
    .{ .word = "amazones", .ipa = "a.ma.zɔn" },
};

/// Mutable override lexicon loaded from JSON or built programmatically.
pub const Lexicon = struct {
    allocator: std.mem.Allocator,
    en: std.StringHashMap([]u8),
    de: std.StringHashMap([]u8),
    fr: std.StringHashMap([]u8),
    zlex_bytes: ?[]const u8 = null,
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
        self.zlex_owned = take_ownership;
    }

    /// Lookup order: user/game override -> attached `.zlex` binary dictionary -> embedded core table.
    pub fn lookup(self: *const Lexicon, locale: Locale, lower_word: []const u8) ?[]const u8 {
        if (self.mapForConst(locale).get(lower_word)) |v| return v;
        if (self.zlex_bytes) |zb| {
            if (ZlexReader.lookupUnchecked(zb, lower_word)) |v| return v;
        }
        return lookupCore(locale, lower_word);
    }
};

pub fn lookupCore(locale: Locale, lower_word: []const u8) ?[]const u8 {
    const table: []const Entry = switch (locale) {
        .en => &core_en,
        .de => &core_de,
        .fr => &core_fr,
    };
    for (table) |e| {
        if (std.mem.eql(u8, e.word, lower_word)) return e.ipa;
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
        return table_off >= header_size and table_off + table_bytes <= str_off and str_off <= bytes.len;
    }

    pub fn lookup(bytes: []const u8, lower_key: []const u8) ?[]const u8 {
        if (!validate(bytes)) return null;
        return lookupUnchecked(bytes, lower_key);
    }

    /// Fast O(log N) binary-search lookup assuming `validate(bytes)` already passed on load/attach.
    pub fn lookupUnchecked(bytes: []const u8, lower_key: []const u8) ?[]const u8 {
        if (bytes.len < header_size) return null;
        const count: usize = std.mem.readInt(u32, bytes[16..20], .little);
        const table_off: usize = @intCast(std.mem.readInt(u64, bytes[24..32], .little));
        const str_off: usize = @intCast(std.mem.readInt(u64, bytes[32..40], .little));
        if (count == 0 or table_off < header_size or str_off > bytes.len or table_off + count * rec_size > str_off) return null;

        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const rec = bytes[table_off + mid * rec_size ..][0..rec_size];
            const k_off: usize = std.mem.readInt(u32, rec[0..4], .little);
            const k_len: usize = std.mem.readInt(u16, rec[4..6], .little);
            const ipa_len: usize = std.mem.readInt(u16, rec[6..8], .little);
            const ipa_off: usize = std.mem.readInt(u32, rec[8..12], .little);
            if (str_off + k_off + k_len > bytes.len or str_off + ipa_off + ipa_len > bytes.len) return null;
            const k = bytes[str_off + k_off .. str_off + k_off + k_len];
            switch (std.mem.order(u8, lower_key, k)) {
                .eq => return bytes[str_off + ipa_off .. str_off + ipa_off + ipa_len],
                .lt => hi = mid,
                .gt => lo = mid + 1,
            }
        }
        return null;
    }

    pub fn build(allocator: std.mem.Allocator, locale: Locale, entries: []const Entry) ![]u8 {
        const sorted = try allocator.dupe(Entry, entries);
        defer allocator.free(sorted);
        std.mem.sort(Entry, sorted, {}, struct {
            fn lt(_: void, a: Entry, b: Entry) bool {
                return std.mem.lessThan(u8, a.word, b.word);
            }
        }.lt);

        var strings: std.ArrayList(u8) = .empty;
        defer strings.deinit(allocator);
        var recs = try allocator.alloc([rec_size]u8, sorted.len);
        defer allocator.free(recs);

        for (sorted, 0..) |e, i| {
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
        const str_off: usize = table_off + sorted.len * rec_size;
        const total: usize = str_off + strings.items.len;
        const out = try allocator.alloc(u8, total);
        @memset(out[0..header_size], 0);
        @memcpy(out[0..4], &ZLEX_MAGIC);
        std.mem.writeInt(u16, out[4..6], 1, .little);
        const loc_s = locale.code();
        @memcpy(out[8 .. 8 + loc_s.len], loc_s);
        std.mem.writeInt(u32, out[16..20], @intCast(sorted.len), .little);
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
    });
    defer a.free(blob);
    try std.testing.expect(ZlexReader.validate(blob));
    try std.testing.expectEqualStrings("ˈleɪʃəm", ZlexReader.lookup(blob, "latium").?);
    try std.testing.expectEqualStrings("ˈæmfəɹə", ZlexReader.lookup(blob, "amphora").?);
    try std.testing.expect(ZlexReader.lookup(blob, "missing") == null);

    var lex = Lexicon.init(a);
    defer lex.deinit();
    try lex.attachZlex(blob, false);
    try std.testing.expectEqualStrings("ˈzɛfəɹ", lex.lookup(.en, "zephyr").?);

    // UTF-8 Latin-1 case folding for German/French capitalized words
    const low_de = try asciiLowerAlloc(a, "Über-Öl-Ärger");
    defer a.free(low_de);
    try std.testing.expectEqualStrings("über-öl-ärger", low_de);
    const low_fr = try asciiLowerAlloc(a, "Égyptiens-Œuvre-Ça");
    defer a.free(low_fr);
    try std.testing.expectEqualStrings("égyptiens-œuvre-ça", low_fr);
}

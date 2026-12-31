#import "YTMUJapanese.h"

#define KANJI @"\\u4e00-\\u9fff\\u3400-\\u4dbf\\uf900-\\ufaff々〆ヶ〇"
#define KANA @"ぁ-ゖァ-ヺー"

static BOOL isKanji(unichar c) {
    return (c >= 0x4e00 && c <= 0x9fff) || (c >= 0x3400 && c <= 0x4dbf) || (c >= 0xf900 && c <= 0xfaff) || c == 0x3005 || c == 0x3006 || c == 0x3007 || c == 0x30f6;
}

static BOOL isHiragana(unichar c) {
    return (c >= 0x3041 && c <= 0x3096) || c == 0x30fc;
}

static BOOL isKatakana(unichar c) {
    return c >= 0x30a1 && c <= 0x30fa;
}

static BOOL containsKanji(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        if (isKanji([text characterAtIndex:i])) return YES;
    }
    return NO;
}

static BOOL isAllHiragana(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        if (!isHiragana([text characterAtIndex:i])) return NO;
    }
    return text.length > 0;
}

static NSString *hiraganaFromKatakana(NSString *text) {
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c >= 0x30a1 && c <= 0x30f6) c -= 0x60;
        [result appendString:[NSString stringWithCharacters:&c length:1]];
    }
    return result;
}

// "a:b c:d" as a dictionary
static NSDictionary<NSString *, NSString *> *pairs(NSString *text) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *pair in [text componentsSeparatedByString:@" "]) {
        NSArray<NSString *> *parts = [pair componentsSeparatedByString:@":"];
        if (parts.count == 2) result[parts[0]] = parts[1];
    }
    return result;
}

static NSDictionary<NSString *, NSString *> *romajiOfKana(void) {
    static NSDictionary *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = pairs(@"あ:a い:i う:u え:e お:o か:ka き:ki く:ku け:ke こ:ko さ:sa し:shi す:su せ:se そ:so た:ta ち:chi つ:tsu て:te と:to "
                       @"な:na に:ni ぬ:nu ね:ne の:no は:ha ひ:hi ふ:fu へ:he ほ:ho ま:ma み:mi む:mu め:me も:mo や:ya ゆ:yu よ:yo ら:ra り:ri る:ru れ:re ろ:ro わ:wa ゐ:i ゑ:e を:o ん:n "
                       @"が:ga ぎ:gi ぐ:gu げ:ge ご:go ざ:za じ:ji ず:zu ぜ:ze ぞ:zo だ:da ぢ:ji づ:zu で:de ど:do ば:ba び:bi ぶ:bu べ:be ぼ:bo ぱ:pa ぴ:pi ぷ:pu ぺ:pe ぽ:po ゔ:vu "
                       @"ぁ:a ぃ:i ぅ:u ぇ:e ぉ:o ゃ:ya ゅ:yu ょ:yo ゎ:wa ゕ:ka ゖ:ka "
                       @"きゃ:kya きゅ:kyu きょ:kyo しゃ:sha しゅ:shu しょ:sho ちゃ:cha ちゅ:chu ちょ:cho にゃ:nya にゅ:nyu にょ:nyo ひゃ:hya ひゅ:hyu ひょ:hyo みゃ:mya みゅ:myu みょ:myo りゃ:rya りゅ:ryu りょ:ryo "
                       @"ぎゃ:gya ぎゅ:gyu ぎょ:gyo じゃ:ja じゅ:ju じょ:jo ぢゃ:ja ぢゅ:ju ぢょ:jo びゃ:bya びゅ:byu びょ:byo ぴゃ:pya ぴゅ:pyu ぴょ:pyo "
                       @"しぇ:she ちぇ:che じぇ:je てぃ:ti でぃ:di とぅ:tu どぅ:du でゅ:dyu てゅ:tyu ふぁ:fa ふぃ:fi ふぇ:fe ふぉ:fo ふゅ:fyu うぃ:wi うぇ:we うぉ:wo ゔぁ:va ゔぃ:vi ゔぇ:ve ゔぉ:vo つぁ:tsa つぃ:tsi つぇ:tse つぉ:tso いぇ:ye くぁ:kwa くぉ:kwo");
    });
    return table;
}

static NSDictionary<NSString *, NSString *> *kanaOfRomaji(void) {
    static NSDictionary *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary *reversed = [NSMutableDictionary dictionary];
        NSDictionary *romaji = romajiOfKana();
        for (NSString *kana in romaji) {
            // Small and old kana are written like others
            if ([@"ぁぃぅぇぉゃゅょゎゕゖゐゑをぢづぢゃぢゅぢょ" rangeOfString:kana].location == NSNotFound) reversed[romaji[kana]] = kana;
        }
        [reversed addEntriesFromDictionary:pairs(@"wo:を si:し ti:ち tu:つ hu:ふ zi:じ du:づ dzu:づ di:ぢ dji:ぢ sya:しゃ syu:しゅ syo:しょ tya:ちゃ tyu:ちゅ tyo:ちょ cya:ちゃ cyu:ちゅ cyo:ちょ zya:じゃ zyu:じゅ zyo:じょ jya:じゃ jyu:じゅ jyo:じょ dya:ぢゃ dyu:ぢゅ dyo:ぢょ")];
        table = [reversed copy];
    });
    return table;
}

// The system doesn't tell づ and ず, or ぢ and じ, apart
static NSString *correctedReading(NSString *reading, NSString *word) {
    static NSDictionary *corrections;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        corrections = pairs(@"続:つず>つづ 綴:つず>つづ 鼓:つずみ>つづみ 縮:ちじ>ちぢ 近付:ちかず>ちかづ 近づ:ちかず>ちかづ 気付:きず>きづ 気づ:きず>きづ 名付:なず>なづ 片付:かたず>かたづ 基付:もとず>もとづ 息衝:いきず>いきづ 色付:いろず>いろづ 鼻血:はなじ>はなぢ 身近:みじか>みぢか 間近:まじか>まぢか 小遣:こずか>こづか 三日月:みかずき>みかづき");
    });
    for (NSString *key in corrections) {
        if ([word rangeOfString:key].location == NSNotFound) continue;
        NSArray<NSString *> *parts = [corrections[key] componentsSeparatedByString:@">"];
        reading = [reading stringByReplacingOccurrencesOfString:parts[0] withString:parts[1]];
    }
    return reading;
}

// The system writes both おお and おう as "ō", and ねえ like ねい. Only some words that are not from Chinese have
// the first ones. The kanji may have another reading, which stays.
static NSString *withLongVowels(NSString *reading, NSString *word) {
    static NSArray<NSArray<NSString *> *> *rules;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray *list = [NSMutableArray array];
        for (NSString *rule in [@"大:おう:おお 多:おう:おお 覆:おう:おお 被:おう:おお 蔽:おう:おお 狼:おうかみ:おおかみ 公:おうやけ:おおやけ 仰:おうせ:おおせ 遠:とう:とお 遠:どう:どお 通:とう:とお 通:どう:どお 十:とう:とお 氷:こう:こお 氷:ごう:ごお 凍:こう:こお 炎:ほのう:ほのお 頬:ほう:ほお 滞:とどこう:とどこお 催:もよう:もよお 憤:いきどう:いきどお 姉:ねい:ねえ" componentsSeparatedByString:@" "]) {
            [list addObject:[rule componentsSeparatedByString:@":"]];
        }
        rules = [list copy];
    });
    for (NSArray<NSString *> *rule in rules) {
        NSUInteger index = [word rangeOfString:rule[0]].location;
        if (index == NSNotFound) continue;
        // At the same place as the kanji, not 大王 だいおう or 二十頭 にじゅっとう
        NSRange range = [reading rangeOfString:rule[1] options:index == 0 ? NSAnchoredSearch : NSBackwardsSearch];
        if (range.location == NSNotFound || (index > 0 && (range.location == 0 || [rule[0] isEqualToString:@"十"]))) continue;
        reading = [reading stringByReplacingCharactersInRange:range withString:rule[2]];
    }
    return reading;
}

// Words that are usually read like this in songs, but may be read in a more formal way otherwise
static NSDictionary<NSString *, NSString *> *commonReadings(void) {
    static NSDictionary *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = pairs(@"嘆い:なげい 私:わたし 私達:わたしたち 私たち:わたしたち 僕等:ぼくら 僕達:ぼくたち 俺達:おれたち 貴方:あなた 貴女:あなた 貴男:あなた 彼女:かのじょ "
                      @"今日:きょう 明日:あした 昨日:きのう 明後日:あさって 一昨日:おととい 今朝:けさ 昨夜:ゆうべ 今夜:こんや 大人:おとな 一人:ひとり 二人:ふたり 独り:ひとり 1人:ひとり 2人:ふたり １人:ひとり ２人:ふたり 一人ぼっち:ひとりぼっち 独りぼっち:ひとりぼっち 一つ:ひとつ 二つ:ふたつ "
                      @"何処:どこ 此処:ここ 其処:そこ 何故:なぜ 何時か:いつか 何時も:いつも 何時までも:いつまでも 何が:なにが 何も:なにも 何を:なにを 何か:なにか 何で:なんで 何だ:なんだ 何て:なんて 何でも:なんでも 何と:なんと 何の:なんの 何な:なんな 何にも:なんにも 何度:なんど 何度も:なんども "
                      @"行く:いく 行っ:いっ 行こう:いこう 行け:いけ 行き:いき 行かない:いかない 行きたい:いきたい 逝く:いく 身体:からだ 家:いえ 他:ほか 側:そば 傍:そば 頬:ほほ 日々:ひび 人々:ひとびと 時々:ときどき 真っ直ぐ:まっすぐ 真っ赤:まっか 真っ白:まっしろ 真っ青:まっさお 笑顔:えがお 瞳:ひとみ 掌:てのひら 永遠:えいえん 紅葉:もみじ 向日葵:ひまわり 桜:さくら 上手く:うまく 上手:じょうず 下手:へた 相応しい:ふさわしい 儚い:はかない 儚く:はかなく 微笑み:ほほえみ 微笑む:ほほえむ 眩しい:まぶしい 眩しく:まぶしく 煌めき:きらめき 煌めく:きらめく 夜空:よぞら 星空:ほしぞら 青空:あおぞら 夕焼け:ゆうやけ 木漏れ日:こもれび 陽だまり:ひだまり 黄昏:たそがれ 陽炎:かげろう 蜃気楼:しんきろう 吐息:といき 欠片:かけら 温もり:ぬくもり "
                      @"宝物:たからもの 行方:ゆくえ 彼方:かなた 夕陽:ゆうひ 夕日:ゆうひ 朝日:あさひ 朝陽:あさひ 陽射し:ひざし 日差し:ひざし 面影:おもかげ 一筋:ひとすじ 一粒:ひとつぶ 一言:ひとこと 一日:いちにち 七色:なないろ 花束:はなたば 花びら:はなびら 花弁:はなびら 足跡:あしあと 傷跡:きずあと 傷痕:きずあと 足音:あしおと 足元:あしもと 耳元:みみもと 茜色:あかねいろ 旅路:たびじ 海辺:うみべ 岸辺:きしべ 窓辺:まどべ 浜辺:はまべ 砂浜:すなはま 人波:ひとなみ 人混み:ひとごみ 産声:うぶごえ 潮風:しおかぜ 春風:はるかぜ 夜風:よかぜ 北風:きたかぜ 街中:まちなか 街角:まちかど 坂道:さかみち 夜道:よみち 夜中:よなか 真夜中:まよなか 闇夜:やみよ 月夜:つきよ 月日:つきひ 今宵:こよい 心地:ここち 居心地:いごこち 灰色:はいいろ 水色:みずいろ 金色:きんいろ 虹色:にじいろ 何色:なにいろ 何者:なにもの 何事:なにごと 日向:ひなた 日陰:ひかげ 木陰:こかげ 日和:ひより 星屑:ほしくず 雨音:あまおと 雨雲:あまぐも 雨上がり:あめあがり 雨宿り:あまやどり 梅雨:つゆ 吹雪:ふぶき 息吹:いぶき 二十歳:はたち 大空:おおぞら 大声:おおごえ 大粒:おおつぶ 歌声:うたごえ 本音:ほんね 弱音:よわね 素顔:すがお 素肌:すはだ 素足:すあし 裸足:はだし 寝顔:ねがお 泣き顔:なきがお 横顔:よこがお 黒髪:くろかみ 前髪:まえがみ 指先:ゆびさき 小指:こゆび 薬指:くすりゆび 目蓋:まぶた 睫毛:まつげ "
                      @"仕草:しぐさ 眼差し:まなざし 台詞:せりふ 悪戯:いたずら 我儘:わがまま 我が儘:わがまま 玩具:おもちゃ 硝子:がらす 煙草:たばこ 珈琲:こーひー 浴衣:ゆかた 流石:さすが 所為:せい 嗚呼:ああ 辛い:つらい 辛く:つらく 辛かった:つらかった 辛さ:つらさ 愛しい:いとしい 愛しさ:いとしさ 愛しく:いとしく 愛おしい:いとおしい 可笑しい:おかしい 可笑しく:おかしく 空っぽ:からっぽ 空回り:からまわり 止まない:やまない 止まぬ:やまぬ 止んだ:やんだ 止んで:やんで 歪む:ゆがむ 歪んだ:ゆがんだ 歪んで:ゆがんで 彷徨う:さまよう 彷徨い:さまよい 彷徨って:さまよって 躊躇う:ためらう 躊躇い:ためらい 躊躇って:ためらって 揺蕩う:たゆたう 微睡み:まどろみ "
                      @"幸せ者:しあわせもの 愚か者:おろかもの 裏切り者:うらぎりもの 怠け者:なまけもの 独り者:ひとりもの 若い者:わかいもの おもちゃ箱:おもちゃばこ オモチャ箱:おもちゃばこ ゴミ箱:ごみばこ ごみ箱:ごみばこ びっくり箱:びっくりばこ 泣き虫:なきむし 流れ星:ながれぼし 夕焼け空:ゆうやけぞら 遊び場:あそびば 帰り道:かえりみち 回り道:まわりみち 渡り鳥:わたりどり 願い事:ねがいごと 隠し事:かくしごと 悩み事:なやみごと 考え事:かんがえごと 忘れ物:わすれもの 落とし物:おとしもの 贈り物:おくりもの 探し物:さがしもの 生き物:いきもの 乗り物:のりもの 独り言:ひとりごと 恋心:こいごころ 真心:まごころ 女心:おんなごころ 男心:おとこごころ 旅人:たびびと 恋人:こいびと "
                      @"朝露:あさつゆ 夜露:よつゆ 朝霧:あさぎり 夕霧:ゆうぎり 朝霞:あさがすみ 朝風:あさかぜ 朝空:あさぞら 夕空:ゆうぞら 夕立:ゆうだち 夕凪:ゆうなぎ 夕闇:ゆうやみ 夕暮れ:ゆうぐれ 宵闇:よいやみ 夜更け:よふけ 夜明け:よあけ 明け方:あけがた 昼下がり:ひるさがり 春雨:はるさめ 夏空:なつぞら 夏雲:なつぐも 夏草:なつくさ 常夏:とこなつ 秋風:あきかぜ 秋雨:あきさめ 秋空:あきぞら 冬空:ふゆぞら 真夏:まなつ 真冬:まふゆ 真昼:まひる 南風:みなみかぜ 西風:にしかぜ 微風:そよかぜ 海風:うみかぜ 松風:まつかぜ 粉雪:こなゆき 初雪:はつゆき 淡雪:あわゆき 白雪:しらゆき 大雪:おおゆき 小雪:こゆき 小雨:こさめ 霧雨:きりさめ 長雨:ながあめ 時雨:しぐれ 雨粒:あまつぶ 雨傘:あまがさ 雨空:あまぞら 雨水:あまみず 雨露:あめつゆ 雪山:ゆきやま 雪国:ゆきぐに 雪道:ゆきみち 白雲:しらくも 黒雲:くろくも 浮雲:うきぐも 雲間:くもま 東雲:しののめ 氷柱:つらら "
                      @"月影:つきかげ 人影:ひとかげ 灯火:ともしび 蛍火:ほたるび 波間:なみま 海原:うなばら 水辺:みずべ 川辺:かわべ 河原:かわら 水鏡:みずかがみ 飛沫:しぶき 泡沫:うたかた 泥水:どろみず 山道:やまみち 山路:やまじ 小道:こみち 裏道:うらみち 近道:ちかみち 花道:はなみち 恋路:こいじ 道標:みちしるべ 荒地:あれち 古里:ふるさと 花園:はなぞの 花畑:はなばたけ 花火:はなび 花嫁:はなよめ 草花:くさばな 枯葉:かれは 枯木:かれき 若葉:わかば 青葉:あおば 二葉:ふたば 双葉:ふたば 四葉:よつば 小鳥:ことり 小石:こいし 小箱:こばこ 小舟:こぶね 小声:こごえ 子猫:こねこ 仔猫:こねこ 黒猫:くろねこ 白猫:しろねこ 鳥籠:とりかご "
                      @"音色:ねいろ 鼻歌:はなうた 恋歌:こいうた 恋文:こいぶみ 言霊:ことだま 戯言:たわごと 寝言:ねごと 寝息:ねいき 溜息:ためいき 涙声:なみだごえ 涙目:なみだめ 口笛:くちぶえ 口癖:くちぐせ 口紅:くちべに 口元:くちもと 目元:めもと 目眩:めまい 眩暈:めまい 目眩く:めくるめく 胸元:むなもと 胸騒ぎ:むなさわぎ 手元:てもと 手首:てくび 手足:てあし 爪先:つまさき 指輪:ゆびわ 右腕:みぎうで 左腕:ひだりうで 右足:みぎあし 左足:ひだりあし 背筋:せすじ 顔色:かおいろ 欠伸:あくび 火傷:やけど 風邪:かぜ 生身:なまみ 奥底:おくそこ 物心:ものごころ 思惑:おもわく 上辺:うわべ 裏腹:うらはら 仲間:なかま 御前:おまえ 素人:しろうと 玄人:くろうと 猛者:もさ 偽物:にせもの 初恋:はつこい 片思い:かたおもい 片想い:かたおもい 片道:かたみち 片隅:かたすみ 片手:かたて 片方:かたほう 片時:かたとき 片言:かたこと 合図:あいず 合鍵:あいかぎ 浮世:うきよ 微睡む:まどろむ 微睡ん:まどろん 微睡:まどろみ "
                      @"一輪:いちりん 一雫:ひとしずく 一息:ひといき 一目:ひとめ 一目惚れ:ひとめぼれ 一握り:ひとにぎり 一際:ひときわ 一途:いちず 数多:あまた 数多く:かずおおく 数多い:かずおおい 今更:いまさら 今頃:いまごろ 七夕:たなばた 如月:きさらぎ 弥生:やよい 皐月:さつき 葉月:はづき 長月:ながつき 師走:しわす 歯車:はぐるま 眼鏡:めがね 団扇:うちわ 神楽:かぐら 我侭:わがまま 内側:うちがわ 外側:そとがわ 裏側:うらがわ 右側:みぎがわ 左側:ひだりがわ 両側:りょうがわ 赤色:あかいろ 青色:あおいろ 黄色:きいろ 緑色:みどりいろ 紫色:むらさきいろ 橙色:だいだいいろ 紅色:べにいろ 桃色:ももいろ 桜色:さくらいろ 空色:そらいろ");
    });
    return table;
}

// Words of several kanji that the system divides and reads like separate ones, 記念日 as きねん ひ. Those here can't be
// told from their ending, or the ending often is a word of its own.
static NSDictionary<NSString *, NSString *> *wholeWords(void) {
    static NSDictionary *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = pairs(@"居場所:いばしょ 合言葉:あいことば 花言葉:はなことば 夢見心地:ゆめみごこち 夢物語:ゆめものがたり 恋物語:こいものがたり 真正面:ましょうめん 真四角:ましかく 生真面目:きまじめ 不真面目:ふまじめ 真面目:まじめ 出来事:できごと 他人事:ひとごと 絵空事:えそらごと 一大事:いちだいじ 大惨事:だいさんじ 不祥事:ふしょうじ 関心事:かんしんじ 日常茶飯事:にちじょうさはんじ "
                      @"一日中:いちにちじゅう 一晩中:ひとばんじゅう 一年中:いちねんじゅう 世界中:せかいじゅう 日本中:にほんじゅう 身体中:からだじゅう 部屋中:へやじゅう 今日中:きょうじゅう 今年中:ことしじゅう 明日中:あしたじゅう 四六時中:しろくじちゅう 午前中:ごぜんちゅう 仲間内:なかまうち "
                      @"第三者:だいさんしゃ 第一人者:だいいちにんしゃ 臆病者:おくびょうもの 人気者:にんきもの 正直者:しょうじきもの 未熟者:みじゅくもの 余所者:よそもの 厄介者:やっかいもの 乱暴者:らんぼうもの 馬鹿者:ばかもの 卑怯者:ひきょうもの 新参者:しんざんもの 無法者:むほうもの 日陰者:ひかげもの 田舎者:いなかもの 邪魔者:じゃまもの 利口者:りこうもの 小心者:しょうしんもの 半端者:はんぱもの 果報者:かほうもの 洒落者:しゃれもの 浮気者:うわきもの 無礼者:ぶれいもの 不器用者:ぶきようもの 不束者:ふつつかもの 与太者:よたもの 放蕩者:ほうとうもの 愛嬌者:あいきょうもの 剽軽者:ひょうきんもの 元気者:げんきもの 呑気者:のんきもの "
                      @"代理人:だいりにん 使用人:しようにん 保証人:ほしょうにん 受取人:うけとりにん 商売人:しょうばいにん 弁護人:べんごにん 怪我人:けがにん 支配人:しはいにん 料理人:りょうりにん 発起人:ほっきにん 管理人:かんりにん 苦労人:くろうにん 被告人:ひこくにん 見物人:けんぶつにん 貧乏人:びんぼうにん 同居人:どうきょにん 案内人:あんないにん 通行人:つうこうにん 交渉人:こうしょうにん 仕事人:しごとにん 仕掛人:しかけにん 依頼人:いらいにん 傍聴人:ぼうちょうにん 参考人:さんこうにん 世話人:せわにん 下宿人:げしゅくにん 犯罪人:はんざいにん 張本人:ちょうほんにん 密売人:みつばいにん 立会人:たちあいにん 奉公人:ほうこうにん 付添人:つきそいにん 仲裁人:ちゅうさいにん 掃除人:そうじにん 天下人:てんかびと "
                      @"洗濯物:せんたくもの 縁起物:えんぎもの 見世物:みせもの 年代物:ねんだいもの 土産物:みやげもの 絵巻物:えまきもの 一生物:いっしょうもの 一点物:いってんもの 時代物:じだいもの 瀬戸物:せともの 小間物:こまもの 世話物:せわもの 邪魔物:じゃまもの 厄介物:やっかいもの "
                      @"一軒家:いっけんや 天皇家:てんのうけ 将軍家:しょうぐんけ 仕事場:しごとば 修羅場:しゅらば 正念場:しょうねんば 土壇場:どたんば 波止場:はとば 火事場:かじば 風呂場:ふろば 作業場:さぎょうば 洗濯場:せんたくば 調理場:ちょうりば 稽古場:けいこば 鉄火場:てっかば 世間体:せけんてい 屋形船:やかたぶね 乳母車:うばぐるま 自分家:じぶんち 子供心:こどもごころ 乙女心:おとめごころ 浮気心:うわきごころ 悪戯心:いたずらごころ 出来心:できごころ "
                      @"応接間:おうせつま 片手間:かたてま 一手間:ひとてま 俗世間:ぞくせけん 自由形:じゆうがた 三日月形:みかづきがた 言葉数:ことばかず 馬鹿力:ばかぢから 心配性:しんぱいしょう 貧乏性:びんぼうしょう 苦労性:くろうしょう 浮気性:うわきしょう 潔癖性:けっぺきしょう 意気地:いくじ 古文書:こもんじょ 風邪薬:かぜぐすり 突破口:とっぱこう 噴火口:ふんかこう 一本橋:いっぽんばし 丸木橋:まるきばし 眼鏡橋:めがねばし 陰陽師:おんみょうじ 居酒屋:いざかや 黄泉路:よみじ 並木路:なみきみち 極彩色:ごくさいしき 国際色:こくさいしょく 保護色:ほごしょく 天然色:てんねんしょく 不用心:ぶようじん 七夕祭:たなばたまつり "
                      @"研究所:けんきゅうじょ 刑務所:けいむしょ 発電所:はつでんしょ 避難所:ひなんじょ 案内所:あんないじょ 停留所:ていりゅうじょ 事務所:じむしょ 市役所:しやくしょ 裁判所:さいばんしょ 洗面所:せんめんじょ 休憩所:きゅうけいじょ "
                      @"遊歩道:ゆうほどう 並木道:なみきみち 砂利道:じゃりみち 一本道:いっぽんみち 散歩道:さんぽみち 武士道:ぶしどう 北海道:ほっかいどう 一番星:いちばんぼし 二番星:にばんぼし 綺羅星:きらぼし 双子星:ふたごぼし 北極星:ほっきょくせい 超新星:ちょうしんせい 一等星:いっとうせい 二等星:にとうせい 三等星:さんとうせい 十五夜:じゅうごや 十六夜:いざよい 星月夜:ほしづきよ 熱帯夜:ねったいや 一昼夜:いっちゅうや "
                      @"商店街:しょうてんがい 繁華街:はんかがい 住宅街:じゅうたくがい 地下街:ちかがい 歓楽街:かんらくがい 温泉街:おんせんがい 中華街:ちゅうかがい 水銀灯:すいぎんとう 走馬灯:そうまとう 蛍光灯:けいこうとう 常夜灯:じょうやとう 万華鏡:まんげきょう 望遠鏡:ぼうえんきょう 顕微鏡:けんびきょう 双眼鏡:そうがんきょう 誕生石:たんじょうせき 時刻表:じこくひょう 文庫本:ぶんこぼん 運転手:うんてんしゅ 五線紙:ごせんし 包装紙:ほうそうし 千代紙:ちよがみ "
                      @"守護神:しゅごしん 貧乏神:びんぼうがみ 疫病神:やくびょうがみ 吸血鬼:きゅうけつき 殺人鬼:さつじんき 天邪鬼:あまのじゃく 不死鳥:ふしちょう 天道虫:てんとうむし 熱帯魚:ねったいぎょ 深海魚:しんかいぎょ 野良犬:のらいぬ 野良猫:のらねこ 臆病風:おくびょうかぜ 隙間風:すきまかぜ 季節風:きせつふう 飛行機雲:ひこうきぐも 入道雲:にゅうどうぐも 積乱雲:せきらんうん 地下水:ちかすい 炭酸水:たんさんすい 化粧水:けしょうすい 砂糖水:さとうみず 不協和音:ふきょうわおん 五十音:ごじゅうおん 効果音:こうかおん 心臓音:しんぞうおん "
                      @"応援歌:おうえんか 子守歌:こもりうた 子守唄:こもりうた 鎮魂歌:ちんこんか 主題歌:しゅだいか 流行歌:りゅうこうか 賛美歌:さんびか 花吹雪:はなふぶき 桜吹雪:さくらふぶき 紙吹雪:かみふぶき 雪景色:ゆきげしき 小夜時雨:さよしぐれ 五月雨:さみだれ 大晦日:おおみそか 摩天楼:まてんろう 千鳥足:ちどりあし 有頂天:うちょうてん 勿忘草:わすれなぐさ 彼岸花:ひがんばな 紫陽花:あじさい 金木犀:きんもくせい 曼珠沙華:まんじゅしゃげ 百日紅:さるすべり 蒲公英:たんぽぽ 山茶花:さざんか "
                      @"春夏秋冬:しゅんかしゅうとう 喜怒哀楽:きどあいらく 花鳥風月:かちょうふうげつ 雪月花:せつげつか 東西南北:とうざいなんぼく 老若男女:ろうにゃくなんにょ 森羅万象:しんらばんしょう 百花繚乱:ひゃっかりょうらん 諸行無常:しょぎょうむじょう 一期一会:いちごいちえ 一喜一憂:いっきいちゆう 三日坊主:みっかぼうず 生年月日:せいねんがっぴ 主人公:しゅじんこう 救世主:きゅうせいしゅ 貴公子:きこうし 未成年:みせいねん 遺伝子:いでんし 世紀末:せいきまつ 不器用:ぶきよう 意地悪:いじわる 心意気:こころいき 逃避行:とうひこう 選択肢:せんたくし 理想郷:りそうきょう 時間帯:じかんたい 街路樹:がいろじゅ 雑木林:ぞうきばやし 記念碑:きねんひ 衝撃波:しょうげきは 電磁波:でんじは 暴風雨:ぼうふうう 普段着:ふだんぎ 寝間着:ねまき 着心地:きごこち 運動靴:うんどうぐつ 水彩画:すいさいが 新聞紙:しんぶんし 一人前:いちにんまえ 一人旅:ひとりたび 百人一首:ひゃくにんいっしゅ "
                      @"一輪花:いちりんか 一欠片:ひとかけら 大海原:おおうなばら 水飛沫:みずしぶき 夏景色:なつげしき 冬景色:ふゆげしき 雪化粧:ゆきげしょう 薄化粧:うすげしょう 水無月:みなづき 神無月:かんなづき");
    });
    return table;
}

// How kanji are read that end another word
static NSDictionary<NSString *, NSString *> *wordEndings(void) {
    static NSDictionary *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = pairs(@"日:び 人:じん 者:しゃ 車:しゃ 物:ぶつ 家:か 場:じょう 国:こく 体:たい 船:せん 店:てん 室:しつ 心:しん 中:ちゅう 上:じょう 内:ない 外:がい 後:ご 度:ど 間:かん 形:けい 数:すう 量:りょう 値:ち 界:かい 力:りょく 金:きん 品:ひん 性:せい 化:か 的:てき 法:ほう 機:き 器:き 会:かい 書:しょ 地:ち 率:りつ 生:せい 師:し 士:し 長:ちょう 館:かん 院:いん 園:えん 港:こう 橋:きょう 箱:ばこ 袋:ぶくろ 話:ばなし 事:ごと 病:びょう 薬:やく 戦:せん 民:みん 児:じ 業:ぎょう 図:ず 口:ぐち 祭:さい 役:やく 庫:こ 作:さく 側:がわ 係:がかり 路:ろ 色:いろ 屋:や 線:せん 感:かん 式:しき 論:ろん 観:かん 学:がく 員:いん 部:ぶ 語:ご 症:しょう 点:てん 期:き 状:じょう 席:せき 座:ざ 隊:たい 団:だん 族:ぞく 欲:よく "
                      @"級:きゅう 系:けい 流:りゅう 圏:けん 層:そう 群:ぐん 編:へん 版:ばん 型:がた 製:せい 用:よう 別:べつ 順:じゅん 派:は 号:ごう 賞:しょう 劇:げき 史:し 画:が 社:しゃ");
    });
    return table;
}

static BOOL isAllKanji(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        if (!isKanji([text characterAtIndex:i])) return NO;
    }
    return text.length > 0;
}

static BOOL hasCharacter(NSString *characters, unichar c) {
    return c != 0 && [characters rangeOfString:[NSString stringWithCharacters:&c length:1] options:NSLiteralSearch].location != NSNotFound;
}

static unichar characterBefore(NSString *line, NSUInteger index) {
    return index > 0 && index <= line.length ? [line characterAtIndex:index - 1] : 0;
}

static unichar characterAt(NSString *line, NSUInteger index) {
    return index < line.length ? [line characterAtIndex:index] : 0;
}

static BOOL isNumber(unichar c) {
    return (c >= '0' && c <= '9') || (c >= 0xff10 && c <= 0xff19) || hasCharacter(@"一二三四五六七八九十零〇", c);
}

// Whether someone's name is before the index, 田中君. Not those that are also usual words, like 星 or 林.
static BOOL isAfterName(NSString *line, NSUInteger index) {
    static NSArray<NSString *> *names;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = [@"佐藤 鈴木 高橋 田中 伊藤 渡辺 渡邉 渡邊 渡部 山本 中村 小林 加藤 吉田 山田 佐々木 山口 松本 井上 木村 斎藤 斉藤 齋藤 齊藤 清水 山崎 阿部 安部 池田 橋本 山下 石川 中島 前田 藤田 後藤 小川 岡田 村上 長谷川 近藤 石井 坂本 遠藤 青木 藤井 西村 福田 太田 三浦 藤原 岡本 松田 中川 中野 原田 小野 田村 竹内 金子 和田 中山 石田 上田 森田 柴田 酒井 工藤 横山 宮崎 宮本 内田 高木 安藤 谷口 大野 丸山 今井 高田 藤本 武田 村田 上野 杉山 増田 平野 大塚 千葉 久保 松井 小島 岩崎 桜井 木下 野口 松尾 菊地 菊池 野村 新井 佐野 杉本 古川 浜田 小松 水野 五十嵐 吉川 山内 西田 西川 北村 安田 伊東 川口 本田 中田 飯田 "
                 @"直人 隼人 健人 勇人 健一 浩一 純一 雄一 翔平 "
                 @"タカシ ヒロシ ケンジ サトシ タロウ ジロウ イチロウ ハルト ユウタ ショウタ ケンタ コウタ ダイスケ ツトム アキラ ケンイチ" componentsSeparatedByString:@" "];
    });
    NSString *before = [line substringToIndex:index];
    for (NSString *name in names) if ([before hasSuffix:name]) return YES;
    unichar last = characterBefore(line, index), previous = characterBefore(line, index - (index > 0));
    if (last == 0) return NO;
    if (hasCharacter(@"〇○◯", last)) return YES;
    // A single letter, T君
    BOOL isLetter = isalpha(last < 128 ? last : 0) != 0;
    if (isLetter) return !(previous < 128 && isalpha(previous)) && previous != '\'' && previous != 0x2019;
    return hasCharacter(@"郎太介助輔斗哉也彦雄樹吾", last) && (isKanji(previous) || isHiragana(previous));
}

// In songs, 君 nearly always is きみ, but the system often reads it like after a name. Returns how much of the line
// it is, or 0 if it is part of another word, 諸君 or 君臨.
static NSUInteger lengthOfYou(NSString *line, NSUInteger index, NSString **reading) {
    if (characterAt(line, index) != 0x541b) return 0;
    if (hasCharacter(@"諸主暴名姫若母父大細幼", characterBefore(line, index))) return 0;
    unichar next = characterAt(line, index + 1);
    if (hasCharacter(@"主臨子命王侯恩国付", next)) return 0;
    BOOL isName = isAfterName(line, index);
    if (hasCharacter(@"達等", next)) {
        *reading = next == 0x7b49 ? (isName ? @"くんら" : @"きみら") : (isName ? @"くんたち" : @"きみたち");
        return 2;
    }
    *reading = isName ? @"くん" : @"きみ";
    return 1;
}

// 時 is another word than the kanji after it, 時私は, and not 時間
static BOOL isTimeBeforeWord(NSString *line, NSUInteger index) {
    if (characterAt(line, index) != 0x6642) return NO;
    unichar previous = characterBefore(line, index), next = characterAt(line, index + 1);
    if (isKanji(previous) || isNumber(previous) || !isKanji(next)) return NO;
    return !hasCharacter(@"間代計空々折期機雨速点分刻給差報効限事候世流系局制宜勢評価節短針鐘論好運化務服津任外内圏産下無鳥辞掲", next);
}

static BOOL isGiven(NSArray<NSArray *> *given, NSUInteger start, NSUInteger length) {
    for (NSArray *range in given) {
        NSRange other = NSMakeRange([range[0] unsignedIntegerValue], [range[1] unsignedIntegerValue]);
        if (NSIntersectionRange(NSMakeRange(start, length), other).length > 0) return YES;
    }
    return NO;
}

// Not 今日 or 一番, which another word follows, and not numbers, 十五日
static BOOL takesEnding(NSString *word, NSString *reading) {
    static NSSet<NSString *> *others;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        others = [NSSet setWithArray:[@"今日 明日 昨日 一昨 一昨日 明後日 毎日 毎朝 毎晩 毎夜 毎週 毎月 毎年 毎回 毎度 今朝 今夜 今晩 今宵 今年 今度 今回 今更 今頃 今迄 今日日 昨夜 昨晩 去年 来年 先週 来週 先月 来月 翌日 翌朝 夕方 朝方 昼間 夜中 真夜中 時々 度々 時折 何時 何処 何故 何度 何回 何人 何年 其処 此処 此方 一人 二人 三人 独り 一度 二度 一番 一瞬 一緒 一生 一層 一杯 全部 全員 全然 全て 沢山 大勢 大分 随分 余程 結局 所詮 丁度 多分 突然 当然 勿論 無論 本当 大体 大抵 大概 案外 始終 延々 段々 益々 元々 最近 最初 最後 以上 以下 以外 以前 以後 普段 貴方 貴女 彼女 彼等 皆様" componentsSeparatedByString:@" "]];
    });
    if (word.length < 2 || !isAllKanji(word) || !isAllHiragana(reading) || [others containsObject:word]) return NO;
    unichar last = characterBefore(word, word.length);
    return !isNumber(last) && !hasCharacter(@"百千万億兆何数幾達等", last);
}

// づ, っ and particles may be written differently in the reading. Keeps the length.
static NSString *foldedKana(NSString *text) {
    NSString *folded = hiraganaFromKatakana(text);
    NSDictionary *same = @{@"づ": @"ず", @"ぢ": @"じ", @"を": @"お", @"は": @"わ", @"へ": @"え", @"っ": @"つ"};
    for (NSString *kana in same) folded = [folded stringByReplacingOccurrencesOfString:kana withString:same[kana]];
    return folded;
}

// Finds the parts of the reading that belong to the kanji between the kana, 振り返る ふりかえる
static NSArray<YTMURuby *> *alignedPieces(NSString *text, NSString *reading) {
    NSMutableArray<NSString *> *runs = [NSMutableArray array];
    NSMutableString *pattern = [NSMutableString stringWithString:@"^"];
    NSUInteger start = 0;
    for (NSUInteger i = 1; i <= text.length; i++) {
        BOOL wasKana = isHiragana([text characterAtIndex:start]) || isKatakana([text characterAtIndex:start]);
        if (i < text.length) {
            unichar c = [text characterAtIndex:i];
            BOOL isKana = !isKanji(c) && (isHiragana(c) || isKatakana(c));
            if (isKanji([text characterAtIndex:start])) wasKana = NO;
            if (isKana == wasKana) continue;
        } else if (isKanji([text characterAtIndex:start])) {
            wasKana = NO;
        }
        NSString *run = [text substringWithRange:NSMakeRange(start, i - start)];
        [runs addObject:run];
        if (wasKana) {
            [pattern appendFormat:@"(%@)", foldedKana(run)];
        } else {
            [pattern appendString:@"(.+?)"];
        }
        start = i;
    }
    [pattern appendString:@"$"];

    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *match = [expression firstMatchInString:foldedKana(reading) options:0 range:NSMakeRange(0, reading.length)];
    if (!match) return nil;

    NSMutableArray<YTMURuby *> *pieces = [NSMutableArray array];
    for (NSUInteger i = 0; i < runs.count; i++) {
        YTMURuby *piece = [[YTMURuby alloc] init];
        piece.text = runs[i];
        unichar c = [runs[i] characterAtIndex:0];
        if (isKanji(c) || !(isHiragana(c) || isKatakana(c))) piece.ruby = [reading substringWithRange:[match rangeAtIndex:i + 1]];
        [pieces addObject:piece];
    }
    return pieces;
}

// The system often reads 時 like after a number. The position is where the word starts in the line.
static NSString *withTime(NSString *reading, NSString *word, NSString *line, NSUInteger position) {
    if ([word rangeOfString:@"時"].location == NSNotFound) return reading;
    unichar previous = characterBefore(line, position);
    if ([word isEqualToString:@"時"]) {
        if (isNumber(previous)) return @"じ";
        // 何時, or a word like 帰宅時
        if (hasCharacter(@"何数", previous) || (isKanji(previous) && isKanji(characterBefore(line, position - 1)))) return reading;
        NSString *before = [line substringToIndex:position];
        for (NSString *end in @[@"暮れ", @"別れ", @"やめ", @"辞め", @"引き", @"食べ"]) if ([before hasSuffix:end]) return @"どき";
        return [reading isEqualToString:@"どき"] ? reading : @"とき";
    }
    NSArray<YTMURuby *> *pieces = reading.length > 0 ? alignedPieces(word, reading) : nil;
    if (!pieces) return reading;
    NSMutableString *result = [NSMutableString string];
    for (YTMURuby *piece in pieces) {
        BOOL isFirst = result.length == 0, isTime = [piece.text isEqualToString:@"時"] && [piece.ruby isEqualToString:@"じ"];
        if (isTime && !(isFirst && (isKanji(previous) || isNumber(previous)))) [result appendString:@"とき"];
        else [result appendString:piece.ruby ?: hiraganaFromKatakana(piece.text)];
    }
    return result;
}

static NSArray<YTMURuby *> *piecesOfWord(NSString *text, NSString *reading) {
    NSArray<YTMURuby *> *pieces = reading && containsKanji(text) ? alignedPieces(text, reading) : nil;
    if (pieces) return pieces;

    YTMURuby *piece = [[YTMURuby alloc] init];
    piece.text = text;
    if (reading && containsKanji(text)) piece.ruby = reading;
    return @[piece];
}

@implementation YTMURuby
@end

@implementation YTMUJapaneseWord
- (BOOL)hasKanji {
    return containsKanji(self.text);
}
@end

NSNotificationName const YTMUJapaneseDidChange = @"YTMUJapaneseDidChange";

static NSString *const kFuriganaKey = @"YTMUltimateLyricsFurigana";
static NSString *const kRomajiKey = @"YTMUltimateLyricsRomaji";

@implementation YTMUJapanese

+ (BOOL)showsFurigana {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kFuriganaKey];
}

+ (void)setShowsFurigana:(BOOL)showsFurigana {
    [[NSUserDefaults standardUserDefaults] setBool:showsFurigana forKey:kFuriganaKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUJapaneseDidChange object:nil];
}

+ (BOOL)showsRomaji {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kRomajiKey];
}

+ (void)setShowsRomaji:(BOOL)showsRomaji {
    [[NSUserDefaults standardUserDefaults] setBool:showsRomaji forKey:kRomajiKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUJapaneseDidChange object:nil];
}

// Not twice the same for lines like ♪ or English ones
+ (NSString *)romajiOfWords:(NSArray<YTMUJapaneseWord *> *)words line:(NSString *)line {
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceCharacterSet];
    NSString *romaji = [self romajiOfWords:words];
    NSString *text = [line stringByTrimmingCharactersInSet:whitespace] ?: @"";
    return [[romaji stringByTrimmingCharactersInSet:whitespace] caseInsensitiveCompare:text] == NSOrderedSame ? nil : romaji;
}

// Some lyrics have the symbols for parts of kanji in place of the kanji, which look the same: ⽌ and 止
+ (NSString *)withUsualKanji:(NSString *)text {
    static NSRegularExpression *lookalikes;
    static NSDictionary<NSString *, NSString *> *others; // Unicode doesn't have them as compatible
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lookalikes = [NSRegularExpression regularExpressionWithPattern:@"[\\u2e80-\\u2fd5\\uf900-\\ufaff]" options:0 error:nil];
        others = pairs(@"⺠:民 ⻁:虎 ⻄:西 ⻆:角 ⻑:長 ⻘:青 ⻝:食 ⻣:骨 ⻤:鬼 ⻨:麦 ⻩:黄 ⻫:斉 ⻭:歯 ⻯:竜 ⻲:亀");
    });
    NSMutableString *result = [text mutableCopy];
    NSArray<NSTextCheckingResult *> *matches = [lookalikes matchesInString:text options:0 range:NSMakeRange(0, text.length)];
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
        NSString *character = [text substringWithRange:match.range];
        [result replaceCharactersInRange:match.range withString:others[character] ?: character.precomposedStringWithCompatibilityMapping];
    }
    return result;
}

+ (BOOL)isJapanese:(NSString *)text {
    NSUInteger count = 0;
    for (NSUInteger i = 0; i < text.length && count < 5; i++) {
        unichar c = [text characterAtIndex:i];
        if ((c >= 0x3041 && c <= 0x3096) || isKatakana(c)) count++;
    }
    return count >= 5;
}

// Most words consist of Japanese syllables and many are particles. Songs in other languages, also those
// with similar syllables like Italian or Indonesian, have at most one of both.
+ (BOOL)isRomanized:(NSString *)text {
    static NSRegularExpression *tag, *native, *word, *syllables;
    static NSSet<NSString *> *particles;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSRegularExpression *(^expression)(NSString *) = ^(NSString *pattern) {
            return [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
        };
        tag = expression(@"\\[[^\\]\\n]*\\]");
        native = expression(@"[\\u3041-\\u30ff\\u4e00-\\u9fff\\uac00-\\ud7af]");
        word = expression(@"\\p{L}+(?:['’]\\p{L}+)*");
        syllables = expression(@"^(?:(?:[kgszjtdnhbpmyrfvw]|[kgnhbpmr]y|sh|ch|ts|dz|cch|tch|ssh|tts|kk|ss|tt|pp|kky|ppy)?[aiueoāīūēōâîûêô]|n(?![aiueoāīūēō]))+$");
        particles = [NSSet setWithArray:[@"wa no ga o wo ni de to mo te ka e he kara boku kimi watashi" componentsSeparatedByString:@" "]];
    });

    text = [tag stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@" "];
    text = text.lowercaseString.precomposedStringWithCanonicalMapping;
    NSRange range = NSMakeRange(0, text.length);
    if ([native numberOfMatchesInString:text options:0 range:range] >= 5) return NO;

    NSArray<NSTextCheckingResult *> *words = [word matchesInString:text options:0 range:range];
    NSUInteger syllableCount = 0, particleCount = 0;
    for (NSTextCheckingResult *match in words) {
        NSString *item = [text substringWithRange:match.range];
        item = [[item stringByReplacingOccurrencesOfString:@"'" withString:@""] stringByReplacingOccurrencesOfString:@"’" withString:@""];
        if ([syllables firstMatchInString:item options:0 range:NSMakeRange(0, item.length)]) syllableCount++;
        if ([particles containsObject:item]) particleCount++;
    }
    return words.count >= 10 && syllableCount >= words.count * 0.6 && particleCount >= words.count * 0.1;
}

+ (NSString *)hiraganaFrom:(NSString *)text {
    text = hiraganaFromKatakana([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]).lowercaseString;
    NSDictionary *longVowels = @{@"ā": @"aa", @"ī": @"ii", @"ū": @"uu", @"ē": @"ei", @"ō": @"ou", @"â": @"aa", @"î": @"ii", @"û": @"uu", @"ê": @"ei", @"ô": @"ou", @"’": @"'", @" ": @"", @"-": @""};
    for (NSString *vowel in longVowels) text = [text stringByReplacingOccurrencesOfString:vowel withString:longVowels[vowel]];

    NSMutableString *result = [NSMutableString string];
    NSUInteger i = 0;
    while (i < text.length) {
        unichar c = [text characterAtIndex:i];
        unichar next = i + 1 < text.length ? [text characterAtIndex:i + 1] : 0;

        // Small kana on their own, 知っ is "shi~tsu"
        if (c == '~') {
            static NSDictionary *small;
            static dispatch_once_t onceToken;
            dispatch_once(&onceToken, ^{
                small = pairs(@"tsu:っ tu:っ ya:ゃ yu:ゅ yo:ょ wa:ゎ ka:ゕ ke:ゖ a:ぁ i:ぃ u:ぅ e:ぇ o:ぉ");
            });
            NSString *smallKana;
            NSUInteger smallLength = MIN(text.length - i - 1, 3);
            for (; smallLength > 0; smallLength--) {
                smallKana = small[[text substringWithRange:NSMakeRange(i + 1, smallLength)]];
                if (smallKana) break;
            }
            if (!smallKana) return nil;
            [result appendString:smallKana];
            i += smallLength + 1;
            continue;
        }
        if (isHiragana(c)) {
            [result appendString:[text substringWithRange:NSMakeRange(i, 1)]];
            i++;
            continue;
        }

        NSString *kana;
        NSUInteger length = MIN(text.length - i, 4);
        for (; length > 0 && !kana; length--) kana = kanaOfRomaji()[[text substringWithRange:NSMakeRange(i, length)]];
        length++;

        // "n" is also in the table, but only if no vowel follows
        if (kana && !(c == 'n' && length == 1)) {
            [result appendString:kana];
            i += length;
        } else if (c == 'n' || (c == 'm' && next && strchr("bmp", next))) {
            [result appendString:@"ん"];
            i += next == '\'' ? 2 : 1;
        } else if ((c == next && c < 128 && strchr("bcdfgjkpqrstz", c)) || (c == 't' && next == 'c')) {
            [result appendString:@"っ"];
            i++;
        } else {
            return nil;
        }
    }
    return result.length > 0 ? result : nil;
}

#pragma mark - Words

// The system divides 知って after っ, and may not know how the first part is read, or leaves out some of it like
// なげ for 嘆い. It is read like the dictionary form, 知る or 言う, and 嘆く.
+ (NSString *)readingOfStem:(NSString *)word {
    static NSDictionary<NSString *, NSString *> *endings; // None of the dictionary forms is in it, this ends
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        endings = pairs(@"っ:るうつく い:くぐう ん:むぶぬ か:く き:く け:く こ:く が:ぐ ぎ:ぐ げ:ぐ ご:ぐ さ:す し:す せ:す そ:す た:つ ち:つ て:つ と:つ "
                        @"な:ぬ に:ぬ ね:ぬ の:ぬ ば:ぶ び:ぶ べ:ぶ ぼ:ぶ ま:む み:む め:む も:む ら:る り:る れ:る ろ:る わ:う え:う お:う");
    });
    for (NSUInteger end = word.length - 1; end > 0 && !isKanji([word characterAtIndex:end]); end--) {
        NSString *stem = [word substringToIndex:end], *rest = [word substringFromIndex:end];
        NSString *candidates = endings[[rest substringToIndex:1]];
        if (!containsKanji(stem) || !isAllHiragana(rest)) return nil;
        for (NSUInteger i = 0; i < candidates.length; i++) {
            NSString *ending = [candidates substringWithRange:NSMakeRange(i, 1)], *form = [stem stringByAppendingString:ending];
            NSArray<NSArray<NSString *> *> *words = [self systemWordsOfText:form];
            NSString *reading = words.firstObject[1];
            if (words.count == 1 && reading.length > 1 && alignedPieces(form, reading)) {
                return [[reading substringToIndex:reading.length - 1] stringByAppendingString:rest];
            }
        }
    }
    return nil;
}

// Pairs of a word and its reading, which is empty if unknown. Has every character of the text.
+ (NSArray<NSArray<NSString *> *> *)systemWordsOfText:(NSString *)text {
    NSMutableArray *words = [NSMutableArray array];
    CFLocaleRef locale = CFLocaleCreate(NULL, CFSTR("ja_JP"));
    CFStringTokenizerRef tokenizer = CFStringTokenizerCreate(NULL, (__bridge CFStringRef)text, CFRangeMake(0, text.length), kCFStringTokenizerUnitWordBoundary, locale);

    NSUInteger end = 0;
    while (tokenizer && CFStringTokenizerAdvanceToNextToken(tokenizer) != kCFStringTokenizerTokenNone) {
        CFRange range = CFStringTokenizerGetCurrentTokenRange(tokenizer);
        if (range.length <= 0 || (NSUInteger)range.location < end) continue;
        if ((NSUInteger)range.location > end) [words addObject:@[[text substringWithRange:NSMakeRange(end, range.location - end)], @""]];

        NSString *latin = CFBridgingRelease(CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription));
        NSString *reading = [latin isKindOfClass:[NSString class]] ? [self hiraganaFrom:latin] : nil;
        NSString *word = [text substringWithRange:NSMakeRange(range.location, range.length)];
        if (word.length > 1 && containsKanji(word) && isHiragana([word characterAtIndex:word.length - 1]) && !(reading && alignedPieces(word, reading))) reading = [self readingOfStem:word] ?: reading;
        [words addObject:@[word, withLongVowels(reading, word) ?: @""]];
        end = range.location + range.length;
    }
    if (end < text.length) [words addObject:@[[text substringFromIndex:end], @""]];

    if (tokenizer) CFRelease(tokenizer);
    if (locale) CFRelease(locale);
    return words;
}

// The user may have chosen one for the kanji only, なげ for 嘆い
+ (NSString *)wholeReading:(NSString *)reading ofWord:(NSString *)word {
    if (word.length < 2 || !isHiragana([word characterAtIndex:word.length - 1]) || alignedPieces(word, reading)) return reading;
    NSString *known = commonReadings()[word] ?: [self readingOfStem:word];
    if (known.length <= reading.length || ![known hasPrefix:reading]) return reading;
    return [word hasSuffix:[known substringFromIndex:reading.length]] ? known : reading;
}

+ (YTMUJapaneseWord *)wordWithText:(NSString *)text reading:(NSString *)reading {
    YTMUJapaneseWord *word = [[YTMUJapaneseWord alloc] init];
    word.text = text;

    NSString *hiragana = hiraganaFromKatakana(text);
    if (isAllHiragana(hiragana)) {
        word.reading = hiragana;
    } else if (containsKanji(text) && isAllHiragana(reading)) {
        word.reading = correctedReading([self wholeReading:reading ofWord:text], text);
    }
    word.pieces = piecesOfWord(text, word.reading);

    // The kana in the word are right, the reading may have others
    if (word.reading && word.pieces.count > 1) {
        NSMutableString *joined = [NSMutableString string];
        for (YTMURuby *piece in word.pieces) [joined appendString:piece.ruby ?: hiraganaFromKatakana(piece.text)];
        word.reading = joined;
    }
    return word;
}

// "あ" and the like after a word is sung by someone else and not its reading
+ (BOOL)isInterjection:(NSString *)reading {
    NSMutableSet *characters = [NSMutableSet set];
    for (NSUInteger i = 0; i < reading.length; i++) [characters addObject:[reading substringWithRange:NSMakeRange(i, 1)]];
    [characters removeObject:@"ー"];
    [characters removeObject:@"っ"];
    return characters.count == 0 || (characters.count == 1 && reading.length > 1);
}

// Removes the readings from the line and returns them as [location, length, reading]
+ (NSArray<NSArray *> *)takeReadingsFromLine:(NSMutableString *)line {
    NSMutableArray *found = [NSMutableArray array];
    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:@"([" KANJI @"][" KANJI KANA @"]*)[ 　]?[(（《〈]([" KANA @"]{1,12})[)）》〉]" options:0 error:nil];

    NSUInteger start = 0;
    while (start < line.length) {
        NSTextCheckingResult *match = [expression firstMatchInString:line options:0 range:NSMakeRange(start, line.length - start)];
        if (!match) break;
        start = NSMaxRange(match.range);

        NSRange textRange = [match rangeAtIndex:1];
        NSString *reading = hiraganaFromKatakana([line substringWithRange:[match rangeAtIndex:2]]);
        if ([self isInterjection:reading]) continue;

        // The shortest end of the text that begins with kanji and can be read like this
        for (NSUInteger i = NSMaxRange(textRange); i-- > textRange.location;) {
            BOOL isStart = isKanji([line characterAtIndex:i]) && (i == textRange.location || !isKanji([line characterAtIndex:i - 1]));
            if (!isStart) continue;
            NSString *text = [line substringWithRange:NSMakeRange(i, NSMaxRange(textRange) - i)];
            if (!alignedPieces(text, reading)) continue;
            [found addObject:@[@(i), @(text.length), reading]];
            [line deleteCharactersInRange:NSMakeRange(NSMaxRange(textRange), NSMaxRange(match.range) - NSMaxRange(textRange))];
            start = NSMaxRange(textRange);
            break;
        }
    }
    return found;
}

// The longest word at the index, or nil
+ (NSString *)keyOfReadings:(NSDictionary *)readings atIndex:(NSUInteger)index ofLine:(NSString *)line {
    NSString *longest;
    for (NSString *key in readings) {
        if (key.length <= longest.length || key.length > line.length - index) continue;
        if ([line compare:key options:NSLiteralSearch range:NSMakeRange(index, key.length)] == NSOrderedSame) longest = key;
    }
    return longest;
}

// Puts the parts of one word together, unless a reading is already given for some of it
+ (NSArray<NSArray<NSString *> *> *)joinedWords:(NSArray<NSArray<NSString *> *> *)words given:(NSArray<NSArray *> *)given {
    NSMutableArray<NSArray<NSString *> *> *result = [NSMutableArray array];
    NSUInteger index = 0, position = 0; // Of the next word, and where it is in the line
    while (index < words.count) {
        NSString *word = words[index][0], *reading = words[index][1];
        NSUInteger next = index + 1, start = position;
        NSMutableString *text = [NSMutableString string];
        BOOL isWhole = NO;
        for (NSUInteger i = index; i < words.count && text.length < 5 && isAllKanji(words[i][0]); i++) {
            [text appendString:words[i][0]];
            NSString *known = wholeWords()[text];
            if (!known || isGiven(given, start, text.length)) continue;
            word = [text copy];
            reading = known;
            next = i + 1;
            isWhole = YES;
        }
        position = start + word.length;
        index = next;

        NSString *previous = result.lastObject[0], *ending = word.length == 1 && !isWhole ? wordEndings()[word] : nil;
        if (ending && wholeWords()[[previous ?: @"" stringByAppendingString:word]]) ending = nil; // Not all of it could be joined
        if (ending && !isGiven(given, start, 1) && takesEnding(previous, result.lastObject[1])) {
            reading = ending;
            if (!isGiven(given, start - previous.length, previous.length)) {
                word = [previous stringByAppendingString:word];
                reading = [result.lastObject[1] stringByAppendingString:ending];
                [result removeLastObject];
            }
        }
        [result addObject:@[word, reading]];
    }
    return result;
}

+ (NSArray<YTMUJapaneseWord *> *)wordsOfLine:(NSString *)originalLine readings:(NSDictionary<NSString *, NSString *> *)readings single:(NSArray<NSArray *> *)single {
    NSMutableString *line = [originalLine mutableCopy];
    NSMutableArray<NSArray *> *fixed = [[self takeReadingsFromLine:line] mutableCopy];
    for (NSArray *reading in single) {
        NSString *word = reading[1];
        NSRange range = NSMakeRange([reading[0] unsignedIntegerValue], word.length);
        if (range.location >= line.length || range.length > line.length - range.location || ![[line substringWithRange:range] isEqualToString:word]) continue;
        for (NSUInteger i = fixed.count; i-- > 0;) {
            NSRange other = NSMakeRange([fixed[i][0] unsignedIntegerValue], [fixed[i][1] unsignedIntegerValue]);
            if (NSIntersectionRange(range, other).length > 0) [fixed removeObjectAtIndex:i];
        }
        [fixed addObject:@[@(range.location), @(range.length), reading[2]]];
    }
    [fixed sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        return [a[0] compare:b[0]];
    }];

    NSUInteger index = 0;
    NSUInteger given = 0; // Next one of those that were in the line
    NSMutableArray<NSArray *> *ranges = [NSMutableArray array];
    while (index < line.length) {
        NSUInteger givenStart = given < fixed.count ? [fixed[given][0] unsignedIntegerValue] : line.length;
        if (index == givenStart) {
            [ranges addObject:fixed[given]];
            index += [fixed[given][1] unsignedIntegerValue];
            given++;
            continue;
        }

        NSString *key = [self keyOfReadings:readings atIndex:index ofLine:line];
        NSString *reading = readings[key ?: @""];
        if (!key) {
            // A kanji beside it makes it another word, 私立 or 作家
            key = [self keyOfReadings:commonReadings() atIndex:index ofLine:line];
            reading = commonReadings()[key ?: @""];
            NSUInteger end = index + key.length;
            BOOL joinsPrevious = key && index > 0 && isKanji([line characterAtIndex:index - 1]) && !isTimeBeforeWord(line, index - 1);
            BOOL joinsNext = key && end < line.length && isKanji([line characterAtIndex:end]) && isKanji([line characterAtIndex:end - 1]);
            if (joinsPrevious || joinsNext) key = nil;
            NSString *you;
            NSUInteger length = key ? 0 : lengthOfYou(line, index, &you);
            if (length > 0) {
                key = [line substringWithRange:NSMakeRange(index, length)];
                reading = you;
            } else if (!key && isTimeBeforeWord(line, index)) {
                key = @"時";
                reading = @"とき";
            }
        }
        if (key && index + key.length <= givenStart) {
            [ranges addObject:@[@(index), @(key.length), reading]];
            index += key.length;
        } else {
            index++;
        }
    }

    NSMutableArray<YTMUJapaneseWord *> *words = [NSMutableArray array];
    NSArray<NSArray<NSString *> *> *systemWords = line.length > 0 ? [self joinedWords:[self systemWordsOfText:line] given:ranges] : @[];
    NSUInteger wordStart = 0;
    NSUInteger position = 0; // Everything before is in words
    NSUInteger rangeIndex = 0;
    for (NSArray<NSString *> *systemWord in systemWords) {
        NSUInteger wordEnd = wordStart + systemWord[0].length;
        while (position < wordEnd) {
            NSArray *range = rangeIndex < ranges.count ? ranges[rangeIndex] : nil;
            NSUInteger rangeStart = range ? [range[0] unsignedIntegerValue] : NSNotFound;
            if (rangeStart == position) {
                NSUInteger length = [range[1] unsignedIntegerValue];
                [words addObject:[self wordWithText:[line substringWithRange:NSMakeRange(position, length)] reading:range[2]]];
                position += length;
                rangeIndex++;
                continue;
            }

            NSUInteger end = MIN(wordEnd, rangeStart);
            if (position == wordStart && end == wordEnd) {
                [words addObject:[self wordWithText:systemWord[0] reading:withTime(systemWord[1], systemWord[0], line, position)]];
            } else {
                // The rest of a word that is partly read differently
                NSUInteger partStart = position;
                for (NSArray<NSString *> *part in [self systemWordsOfText:[line substringWithRange:NSMakeRange(position, end - position)]]) {
                    [words addObject:[self wordWithText:part[0] reading:withTime(part[1], part[0], line, partStart)]];
                    partStart += part[0].length;
                }
            }
            position = end;
        }
        wordStart = wordEnd;
    }
    return words;
}

#pragma mark - Romaji

static NSString *replacePattern(NSString *pattern, NSString *text, NSString *replacement) {
    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    return [expression stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:replacement];
}

static NSString *romajiOfReading(NSString *reading) {
    NSMutableString *result = [NSMutableString string];
    BOOL isDoubled = NO;
    NSUInteger i = 0;
    while (i < reading.length) {
        NSString *kana = [reading substringWithRange:NSMakeRange(i, 1)];
        if ([kana isEqualToString:@"っ"]) {
            isDoubled = YES;
            i++;
            continue;
        }
        if ([kana isEqualToString:@"ー"]) {
            if (result.length > 0) [result appendString:[result substringFromIndex:result.length - 1]];
            i++;
            continue;
        }

        NSString *romaji = i + 1 < reading.length ? romajiOfKana()[[reading substringWithRange:NSMakeRange(i, 2)]] : nil;
        i += romaji ? 2 : 1;
        if (!romaji) romaji = romajiOfKana()[kana] ?: kana;

        if (isDoubled && !strchr("aiueon", [romaji characterAtIndex:0])) {
            [result appendString:[romaji hasPrefix:@"ch"] ? @"t" : [romaji substringToIndex:1]];
        }
        // こんや is not こにゃ
        if ([result hasSuffix:@"n"] && i >= 2 && strchr("aiueoy", [romaji characterAtIndex:0])) [result appendString:@"'"];
        [result appendString:romaji];
        isDoubled = NO;
    }
    return result;
}

// Whether only quotes are between the っ before the index and what it doubles, 「ぎゅっ」て. After an exclamation
// there may be any other word.
static BOOL doublesAfterQuotes(NSArray<YTMUJapaneseWord *> *words, NSUInteger index) {
    static NSCharacterSet *others;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        others = [NSCharacterSet characterSetWithCharactersInString:@"「」『』｢｣《》〈〉【】（）()“”\"‘’' 　"].invertedSet;
    });
    BOOL hasQuote = NO;
    for (; index < words.count; index++) {
        NSString *text = words[index].text;
        if (words[index].reading) return hasQuote && [@"てとたち" containsString:[text substringToIndex:1]];
        if ([text rangeOfCharacterFromSet:others].location != NSNotFound) return NO;
        if ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length > 0) hasQuote = YES;
    }
    return NO;
}

+ (NSString *)romajiOfWords:(NSArray<YTMUJapaneseWord *> *)words {
    static NSSet *particles, *endings, *afterDa, *afterGu;
    static NSRegularExpression *formOfGu;
    static NSDictionary *spoken, *marks;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // は and へ are only read わ and え as a particle
        spoken = pairs(@"は:わ へ:え には:にわ では:でわ とは:とわ からは:からわ のは:のわ こんにちは:こんにちわ こんばんは:こんばんわ それでは:それでわ じゃは:じゃわ へは:えわ への:えの へと:えと");
        particles = [NSSet setWithArray:[@"は が を に へ と も の で から まで より や か ね よ な けど けれど けども けれども" componentsSeparatedByString:@" "]];
        // Belong to the verb before them
        endings = [NSSet setWithArray:[@"た て たら たり ます まし ませ ました ません ん ない なかっ なく なきゃ たい たかっ たく ば う れる られ られる れ せる せ させ てる てい てた ちゃ ちゃう ちゃっ ず ぬ" componentsSeparatedByString:@" "]];
        // だから and だけど, but not the だ of 死んだから
        afterDa = [NSSet setWithArray:[@"から けど けれど けども けれども" componentsSeparatedByString:@" "]];
        // 繋いだ and 急いで, but not 願いだ
        formOfGu = [NSRegularExpression regularExpressionWithPattern:@"(?:[繋継次接注泳急脱騒防稼担仰扇塞漕嗅凌紡研剥削薙凪跨貢濯喘嫁寛捥]|[揺和安薄]ら)い$" options:0 error:nil];
        afterGu = [NSSet setWithArray:[@"だ で だら だり でる でた でて でい" componentsSeparatedByString:@" "]];
        marks = pairs(@"、:, 。:. ！:! ？:? 「:“ 」:” 『:“ 』:” ｢:“ ｣:” 《:“ 》:” 〈:“ 〉:” 【:[ 】:] （:( ）:) 〜:~ ～:~ …:... ・:·");
    });

    // Joins words that are written as one
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    YTMUJapaneseWord *previous;
    NSMutableString *reading = [NSMutableString string];
    for (NSUInteger index = 0; index < words.count; index++) {
        YTMUJapaneseWord *word = words[index];
        if (word.reading) {
            BOOL isEnding = previous.reading && ![particles containsObject:previous.text] && [endings containsObject:word.text];
            BOOL followsN = previous.hasKanji && [previous.text hasSuffix:@"ん"] && [@[@"で", @"だ", @"だら"] containsObject:word.text];
            BOOL followsGu = previous.hasKanji && [afterGu containsObject:word.text] && [formOfGu firstMatchInString:previous.text options:0 range:NSMakeRange(0, previous.text.length)];
            BOOL isDakara = ([reading isEqualToString:@"だ"] && [afterDa containsObject:word.text]) || ([reading isEqualToString:@"だけ"] && [word.text isEqualToString:@"ど"]);
            BOOL isCounter = [@[@"ひと", @"ふた"] containsObject:reading] && [word.text isEqualToString:@"つ"]; // ひとつ
            BOOL isSmallTsu = [word.text isEqualToString:@"っ"]; // Divided from its word
            if (reading.length > 0 && !isEnding && !followsN && !followsGu && !isDakara && !isCounter && !isSmallTsu && ![reading hasSuffix:@"っ"]) {
                [parts addObject:romajiOfReading(reading)];
                [reading setString:@""];
            }
            [reading appendString:spoken[word.text] ?: word.reading];
        } else {
            BOOL isDoubled = [reading hasSuffix:@"っ"] && doublesAfterQuotes(words, index);
            if (reading.length > 0) [parts addObject:[romajiOfReading(reading) stringByAppendingString:isDoubled ? @"t" : @""]];
            [reading setString:@""];
            // Several marks in a row are one word, like ？」
            NSMutableString *text = [NSMutableString string];
            for (NSUInteger i = 0; i < word.text.length; i++) {
                NSString *character = [word.text substringWithRange:NSMakeRange(i, 1)];
                [text appendString:marks[character] ?: character];
            }
            [parts addObject:text];
        }
        previous = word;
    }
    if (reading.length > 0) [parts addObject:romajiOfReading(reading)];

    NSString *result = [parts componentsJoinedByString:@" "];
    result = replacePattern(@"[ 　]+", result, @" ");
    // Opening marks belong to what follows and closing ones to what is before, also if the other one is in another line
    result = replacePattern(@" ([,.!?)\\]”~])", result, @"$1");
    result = replacePattern(@"([(\\[“]) ", result, @"$1");
    result = replacePattern(@"([,.!?)\\]”~])([(\\[“])", result, @"$1 $2");
    result = replacePattern(@"\\.{4,}", result, @"...");
    result = replacePattern(@"[“”]", result, @"\"");
    return [result stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

@end

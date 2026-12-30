/// For each combining mark, the Latin letters it joins, each followed by what
/// they make together. File names from macOS come this way.
const _pairs = {
  0x0300: 'AÀEÈIÌNǸOÒUÙWẀYỲaàeèiìnǹoòuùwẁyỳ¨῭ÂẦÊỀÔỒÜǛâầêềôồüǜĂẰăằĒḔēḕŌṐōṑƠỜơờƯỪưừϊῒϋῢ',
  0x0301: 'AÁCĆEÉGǴIÍKḰLĹMḾNŃOÓPṔRŔSŚUÚWẂYÝZŹaácćeégǵiíkḱlĺmḿnńoópṕrŕsśuúwẃyýzź¨΅ÆǼØǾæǽøǿÂẤÅǺÇḈÊẾÏḮÔỐÕṌÜǗâấåǻçḉêếïḯôốõṍüǘĂẮăắĒḖēḗŌṒōṓŨṸũṹƠỚơớƯỨưứϊΐϋΰ',
  0x0302: 'AÂCĈEÊGĜHĤIÎJĴOÔSŜUÛWŴYŶZẐaâcĉeêgĝhĥiîjĵoôsŝuûwŵyŷzẑẠẬạậẸỆẹệỌỘọộ',
  0x0303: 'AÃEẼIĨNÑOÕUŨVṼYỸaãeẽiĩnñoõuũvṽyỹÂẪÊỄÔỖâẫêễôỗĂẴăẵƠỠơỡƯỮưữ',
  0x0304: 'AĀEĒGḠIĪOŌUŪYȲaāeēgḡiīoōuūyȳÆǢæǣÄǞÕȬÖȪÜǕäǟõȭöȫüǖǪǬǫǭȦǠȧǡȮȰȯȱḶḸḷḹṚṜṛṝ',
  0x0306: 'AĂEĔGĞIĬOŎUŬaăeĕgğiĭoŏuŭȨḜȩḝẠẶạặ',
  0x0307: 'AȦBḂCĊDḊEĖFḞGĠHḢIİMṀNṄOȮPṖRṘSṠTṪWẆXẊYẎZŻaȧbḃcċdḋeėfḟgġhḣmṁnṅoȯpṗrṙsṡtṫwẇxẋyẏzżſẛŚṤśṥŠṦšṧṢṨṣṩ',
  0x0308: 'AÄEËHḦIÏOÖUÜWẄXẌYŸaäeëhḧiïoötẗuüwẅxẍyÿÕṎõṏŪṺūṻ',
  0x0309: 'AẢEẺIỈOỎUỦYỶaảeẻiỉoỏuủyỷÂẨÊỂÔỔâẩêểôổĂẲăẳƠỞơởƯỬưử',
  0x030A: 'AÅUŮaåuůwẘyẙ',
  0x030B: 'OŐUŰoőuű',
  0x030C: 'AǍCČDĎEĚGǦHȞIǏKǨLĽNŇOǑRŘSŠTŤUǓZŽaǎcčdďeěgǧhȟiǐjǰkǩlľnňoǒrřsštťuǔzžƷǮÜǙüǚ',
  0x0323: 'AẠBḄDḌEẸHḤIỊKḲLḶMṂNṆOỌRṚSṢTṬUỤVṾWẈYỴZẒaạbḅdḍeẹhḥiịkḳlḷmṃnṇoọrṛsṣtṭuụvṿwẉyỵzẓÂẬÊỆÔỘâậêệôộĂẶăặƠỢơợƯỰưựṠṨṡṩ',
  0x0327: 'CÇDḐEȨGĢHḨKĶLĻNŅRŖSŞTŢcçdḑeȩgģhḩkķlļnņrŗsştţĆḈćḉĔḜĕḝ',
  0x0328: 'AĄEĘIĮOǪUŲaąeęiįoǫuųŌǬōǭ',
};

final Map<int, Map<int, int>> _composed = {
  for (final MapEntry(:key, :value) in _pairs.entries)
    key: {
      for (var i = 0; i < value.length; i += 2)
        value.codeUnitAt(i): value.codeUnitAt(i + 1),
    },
};

/// The one character that [letter] and [mark] make, or null.
int? composeMark(int letter, int mark) => _composed[mark]?[letter];

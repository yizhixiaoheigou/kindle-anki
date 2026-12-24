/*
 * Browser port of the desktop converter pipeline (tools/kindle_anki_importer.py
 * + kindle_apkg.py + kindle_cards.py + kindle_bundle.py). The conversion runs
 * entirely inside the visitor's browser; the Kindle plugin never unpacks Anki
 * files, it only receives the finished kindle-anki zip produced here.
 *
 * The port mirrors the Python behaviour card for card so the same .apkg
 * converts to the same pack JSON on both paths; tests/test_kindle_web_converter.py
 * pins this against the Python importer.
 */
(function (root, factory) {
    "use strict";
    var apkg = (typeof module !== "undefined" && module.exports)
        ? require("./apkg.js")
        : root.KindleApkg;
    var api = factory(apkg);
    if (typeof module !== "undefined" && module.exports) {
        module.exports = api;
    } else {
        root.KindleAnkiConvert = api;
    }
})(typeof self !== "undefined" ? self : this, function (K) {
    "use strict";

    var FORMAT_NAME = "kindle-anki";
    var FORMAT_VERSION = 1;
    var PACK_SUFFIX = ".kindle-anki.json";
    var ZIP_SUFFIX = ".kindle-anki.zip";
    var MEDIA_SUFFIX = ".kindle-anki.media";
    var MAX_OPTIONS = 64;
    var MAX_CARDS = 100000;
    var MAX_IMAGES_PER_CARD = 8;

    function AnkiError(message) {
        var error = new Error(message);
        error.name = "AnkiError";
        return error;
    }
    function PackageError(message) {
        var error = new Error(message);
        error.name = "KindlePackageError";
        return error;
    }

    // ------------------------------------------------------------------
    // Character references (html.unescape)
    // ------------------------------------------------------------------

    // Every name HTML knows, each after its character's code: the table of
    // Python's html.entities. Split up when the first one is needed.
    var ENTITY_NAMES =
        "9 Tab;a NewLine;21 excl;22 QUOT quot;23 num;24 dollar;25 percnt;26 AMP amp;27 apos;28 lpar;29 rpar;" +
        "2a ast midast;2b plus;2c comma;2e period;2f sol;3a colon;3b semi;3c LT lt;3c+20d2 nvlt;3d equals;" +
        "3d+20e5 bne;3e GT gt;3e+20d2 nvgt;3f quest;40 commat;5b lbrack lsqb;5c bsol;5d rbrack rsqb;5e Hat;" +
        "5f UnderBar lowbar;60 DiacriticalGrave grave;66+6a fjlig;7b lbrace lcub;7c VerticalLine verbar vert;" +
        "7d rbrace rcub;a0 NonBreakingSpace nbsp;a1 iexcl;a2 cent;a3 pound;a4 curren;a5 yen;a6 brvbar;a7 sect;" +
        "a8 Dot DoubleDot die uml;a9 COPY copy;aa ordf;ab laquo;ac not;ad shy;ae REG circledR reg;af macr strns;" +
        "b0 deg;b1 PlusMinus plusmn pm;b2 sup2;b3 sup3;b4 DiacriticalAcute acute;b5 micro;b6 para;" +
        "b7 CenterDot centerdot middot;b8 Cedilla cedil;b9 sup1;ba ordm;bb raquo;bc frac14;bd frac12 half;" +
        "be frac34;bf iquest;c0 Agrave;c1 Aacute;c2 Acirc;c3 Atilde;c4 Auml;c5 Aring angst;c6 AElig;c7 Ccedil;" +
        "c8 Egrave;c9 Eacute;ca Ecirc;cb Euml;cc Igrave;cd Iacute;ce Icirc;cf Iuml;d0 ETH;d1 Ntilde;d2 Ograve;" +
        "d3 Oacute;d4 Ocirc;d5 Otilde;d6 Ouml;d7 times;d8 Oslash;d9 Ugrave;da Uacute;db Ucirc;dc Uuml;dd Yacute;" +
        "de THORN;df szlig;e0 agrave;e1 aacute;e2 acirc;e3 atilde;e4 auml;e5 aring;e6 aelig;e7 ccedil;e8 egrave;" +
        "e9 eacute;ea ecirc;eb euml;ec igrave;ed iacute;ee icirc;ef iuml;f0 eth;f1 ntilde;f2 ograve;f3 oacute;" +
        "f4 ocirc;f5 otilde;f6 ouml;f7 div divide;f8 oslash;f9 ugrave;fa uacute;fb ucirc;fc uuml;fd yacute;" +
        "fe thorn;ff yuml;100 Amacr;101 amacr;102 Abreve;103 abreve;104 Aogon;105 aogon;106 Cacute;107 cacute;" +
        "108 Ccirc;109 ccirc;10a Cdot;10b cdot;10c Ccaron;10d ccaron;10e Dcaron;10f dcaron;110 Dstrok;111 dstrok;" +
        "112 Emacr;113 emacr;116 Edot;117 edot;118 Eogon;119 eogon;11a Ecaron;11b ecaron;11c Gcirc;11d gcirc;" +
        "11e Gbreve;11f gbreve;120 Gdot;121 gdot;122 Gcedil;124 Hcirc;125 hcirc;126 Hstrok;127 hstrok;128 Itilde;" +
        "129 itilde;12a Imacr;12b imacr;12e Iogon;12f iogon;130 Idot;131 imath inodot;132 IJlig;133 ijlig;" +
        "134 Jcirc;135 jcirc;136 Kcedil;137 kcedil;138 kgreen;139 Lacute;13a lacute;13b Lcedil;13c lcedil;" +
        "13d Lcaron;13e lcaron;13f Lmidot;140 lmidot;141 Lstrok;142 lstrok;143 Nacute;144 nacute;145 Ncedil;" +
        "146 ncedil;147 Ncaron;148 ncaron;149 napos;14a ENG;14b eng;14c Omacr;14d omacr;150 Odblac;151 odblac;" +
        "152 OElig;153 oelig;154 Racute;155 racute;156 Rcedil;157 rcedil;158 Rcaron;159 rcaron;15a Sacute;" +
        "15b sacute;15c Scirc;15d scirc;15e Scedil;15f scedil;160 Scaron;161 scaron;162 Tcedil;163 tcedil;" +
        "164 Tcaron;165 tcaron;166 Tstrok;167 tstrok;168 Utilde;169 utilde;16a Umacr;16b umacr;16c Ubreve;" +
        "16d ubreve;16e Uring;16f uring;170 Udblac;171 udblac;172 Uogon;173 uogon;174 Wcirc;175 wcirc;176 Ycirc;" +
        "177 ycirc;178 Yuml;179 Zacute;17a zacute;17b Zdot;17c zdot;17d Zcaron;17e zcaron;192 fnof;1b5 imped;" +
        "1f5 gacute;237 jmath;2c6 circ;2c7 Hacek caron;2d8 Breve breve;2d9 DiacriticalDot dot;2da ring;2db ogon;" +
        "2dc DiacriticalTilde tilde;2dd DiacriticalDoubleAcute dblac;311 DownBreve;391 Alpha;392 Beta;393 Gamma;" +
        "394 Delta;395 Epsilon;396 Zeta;397 Eta;398 Theta;399 Iota;39a Kappa;39b Lambda;39c Mu;39d Nu;39e Xi;" +
        "39f Omicron;3a0 Pi;3a1 Rho;3a3 Sigma;3a4 Tau;3a5 Upsilon;3a6 Phi;3a7 Chi;3a8 Psi;3a9 Omega ohm;" +
        "3b1 alpha;3b2 beta;3b3 gamma;3b4 delta;3b5 epsi epsilon;3b6 zeta;3b7 eta;3b8 theta;3b9 iota;3ba kappa;" +
        "3bb lambda;3bc mu;3bd nu;3be xi;3bf omicron;3c0 pi;3c1 rho;3c2 sigmaf sigmav varsigma;3c3 sigma;3c4 tau;" +
        "3c5 upsi upsilon;3c6 phi;3c7 chi;3c8 psi;3c9 omega;3d1 thetasym thetav vartheta;3d2 Upsi upsih;" +
        "3d5 phiv straightphi varphi;3d6 piv varpi;3dc Gammad;3dd digamma gammad;3f0 kappav varkappa;" +
        "3f1 rhov varrho;3f5 epsiv straightepsilon varepsilon;3f6 backepsilon bepsi;401 IOcy;402 DJcy;403 GJcy;" +
        "404 Jukcy;405 DScy;406 Iukcy;407 YIcy;408 Jsercy;409 LJcy;40a NJcy;40b TSHcy;40c KJcy;40e Ubrcy;" +
        "40f DZcy;410 Acy;411 Bcy;412 Vcy;413 Gcy;414 Dcy;415 IEcy;416 ZHcy;417 Zcy;418 Icy;419 Jcy;41a Kcy;" +
        "41b Lcy;41c Mcy;41d Ncy;41e Ocy;41f Pcy;420 Rcy;421 Scy;422 Tcy;423 Ucy;424 Fcy;425 KHcy;426 TScy;" +
        "427 CHcy;428 SHcy;429 SHCHcy;42a HARDcy;42b Ycy;42c SOFTcy;42d Ecy;42e YUcy;42f YAcy;430 acy;431 bcy;" +
        "432 vcy;433 gcy;434 dcy;435 iecy;436 zhcy;437 zcy;438 icy;439 jcy;43a kcy;43b lcy;43c mcy;43d ncy;" +
        "43e ocy;43f pcy;440 rcy;441 scy;442 tcy;443 ucy;444 fcy;445 khcy;446 tscy;447 chcy;448 shcy;449 shchcy;" +
        "44a hardcy;44b ycy;44c softcy;44d ecy;44e yucy;44f yacy;451 iocy;452 djcy;453 gjcy;454 jukcy;455 dscy;" +
        "456 iukcy;457 yicy;458 jsercy;459 ljcy;45a njcy;45b tshcy;45c kjcy;45e ubrcy;45f dzcy;2002 ensp;" +
        "2003 emsp;2004 emsp13;2005 emsp14;2007 numsp;2008 puncsp;2009 ThinSpace thinsp;" +
        "200a VeryThinSpace hairsp;" +
        "200b NegativeMediumSpace NegativeThickSpace NegativeThinSpace NegativeVeryThinSpace ZeroWidthSpace;" +
        "200c zwnj;200d zwj;200e lrm;200f rlm;2010 dash hyphen;2013 ndash;2014 mdash;2015 horbar;" +
        "2016 Verbar Vert;2018 OpenCurlyQuote lsquo;2019 CloseCurlyQuote rsquo rsquor;201a lsquor sbquo;" +
        "201c OpenCurlyDoubleQuote ldquo;201d CloseCurlyDoubleQuote rdquo rdquor;201e bdquo ldquor;2020 dagger;" +
        "2021 Dagger ddagger;2022 bull bullet;2025 nldr;2026 hellip mldr;2030 permil;2031 pertenk;2032 prime;" +
        "2033 Prime;2034 tprime;2035 backprime bprime;2039 lsaquo;203a rsaquo;203e OverBar oline;2041 caret;" +
        "2043 hybull;2044 frasl;204f bsemi;2057 qprime;205f MediumSpace;205f+200a ThickSpace;2060 NoBreak;" +
        "2061 ApplyFunction af;2062 InvisibleTimes it;2063 InvisibleComma ic;20ac euro;20db TripleDot tdot;" +
        "20dc DotDot;2102 Copf complexes;2105 incare;210a gscr;210b HilbertSpace Hscr hamilt;" +
        "210c Hfr Poincareplane;210d Hopf quaternions;210e planckh;210f hbar hslash planck plankv;" +
        "2110 Iscr imagline;2111 Ifr Im image imagpart;2112 Laplacetrf Lscr lagran;2113 ell;2115 Nopf naturals;" +
        "2116 numero;2117 copysr;2118 weierp wp;2119 Popf primes;211a Qopf rationals;211b Rscr realine;" +
        "211c Re Rfr real realpart;211d Ropf reals;211e rx;2122 TRADE trade;2124 Zopf integers;2127 mho;" +
        "2128 Zfr zeetrf;2129 iiota;212c Bernoullis Bscr bernou;212d Cayleys Cfr;212f escr;2130 Escr expectation;" +
        "2131 Fouriertrf Fscr;2133 Mellintrf Mscr phmmat;2134 order orderof oscr;2135 alefsym aleph;2136 beth;" +
        "2137 gimel;2138 daleth;2145 CapitalDifferentialD DD;2146 DifferentialD dd;" +
        "2147 ExponentialE ee exponentiale;2148 ImaginaryI ii;2153 frac13;2154 frac23;2155 frac15;2156 frac25;" +
        "2157 frac35;2158 frac45;2159 frac16;215a frac56;215b frac18;215c frac38;215d frac58;215e frac78;" +
        "2190 LeftArrow ShortLeftArrow larr leftarrow slarr;2191 ShortUpArrow UpArrow uarr uparrow;" +
        "2192 RightArrow ShortRightArrow rarr rightarrow srarr;2193 DownArrow ShortDownArrow darr downarrow;" +
        "2194 LeftRightArrow harr leftrightarrow;2195 UpDownArrow updownarrow varr;" +
        "2196 UpperLeftArrow nwarr nwarrow;2197 UpperRightArrow nearr nearrow;2198 LowerRightArrow searr searrow;" +
        "2199 LowerLeftArrow swarr swarrow;219a nlarr nleftarrow;219b nrarr nrightarrow;" +
        "219d rarrw rightsquigarrow;219d+338 nrarrw;219e Larr twoheadleftarrow;219f Uarr;" +
        "21a0 Rarr twoheadrightarrow;21a1 Darr;21a2 larrtl leftarrowtail;21a3 rarrtl rightarrowtail;" +
        "21a4 LeftTeeArrow mapstoleft;21a5 UpTeeArrow mapstoup;21a6 RightTeeArrow map mapsto;" +
        "21a7 DownTeeArrow mapstodown;21a9 hookleftarrow larrhk;21aa hookrightarrow rarrhk;" +
        "21ab larrlp looparrowleft;21ac looparrowright rarrlp;21ad harrw leftrightsquigarrow;" +
        "21ae nharr nleftrightarrow;21b0 Lsh lsh;21b1 Rsh rsh;21b2 ldsh;21b3 rdsh;21b5 crarr;" +
        "21b6 cularr curvearrowleft;21b7 curarr curvearrowright;21ba circlearrowleft olarr;" +
        "21bb circlearrowright orarr;21bc LeftVector leftharpoonup lharu;" +
        "21bd DownLeftVector leftharpoondown lhard;21be RightUpVector uharr upharpoonright;" +
        "21bf LeftUpVector uharl upharpoonleft;21c0 RightVector rharu rightharpoonup;" +
        "21c1 DownRightVector rhard rightharpoondown;21c2 RightDownVector dharr downharpoonright;" +
        "21c3 LeftDownVector dharl downharpoonleft;21c4 RightArrowLeftArrow rightleftarrows rlarr;" +
        "21c5 UpArrowDownArrow udarr;21c6 LeftArrowRightArrow leftrightarrows lrarr;21c7 leftleftarrows llarr;" +
        "21c8 upuparrows uuarr;21c9 rightrightarrows rrarr;21ca ddarr downdownarrows;" +
        "21cb ReverseEquilibrium leftrightharpoons lrhar;21cc Equilibrium rightleftharpoons rlhar;" +
        "21cd nLeftarrow nlArr;21ce nLeftrightarrow nhArr;21cf nRightarrow nrArr;" +
        "21d0 DoubleLeftArrow Leftarrow lArr;21d1 DoubleUpArrow Uparrow uArr;" +
        "21d2 DoubleRightArrow Implies Rightarrow rArr;21d3 DoubleDownArrow Downarrow dArr;" +
        "21d4 DoubleLeftRightArrow Leftrightarrow hArr iff;21d5 DoubleUpDownArrow Updownarrow vArr;21d6 nwArr;" +
        "21d7 neArr;21d8 seArr;21d9 swArr;21da Lleftarrow lAarr;21db Rrightarrow rAarr;21dd zigrarr;" +
        "21e4 LeftArrowBar larrb;21e5 RightArrowBar rarrb;21f5 DownArrowUpArrow duarr;21fd loarr;21fe roarr;" +
        "21ff hoarr;2200 ForAll forall;2201 comp complement;2202 PartialD part;2202+338 npart;2203 Exists exist;" +
        "2204 NotExists nexist nexists;2205 empty emptyset emptyv varnothing;2207 Del nabla;" +
        "2208 Element in isin isinv;2209 NotElement notin notinva;220b ReverseElement SuchThat ni niv;" +
        "220c NotReverseElement notni notniva;220f Product prod;2210 Coproduct coprod;2211 Sum sum;2212 minus;" +
        "2213 MinusPlus mnplus mp;2214 dotplus plusdo;2216 Backslash setminus setmn smallsetminus ssetmn;" +
        "2217 lowast;2218 SmallCircle compfn;221a Sqrt radic;221d Proportional prop propto varpropto vprop;" +
        "221e infin;221f angrt;2220 ang angle;2220+20d2 nang;2221 angmsd measuredangle;2222 angsph;" +
        "2223 VerticalBar mid shortmid smid;2224 NotVerticalBar nmid nshortmid nsmid;" +
        "2225 DoubleVerticalBar par parallel shortparallel spar;" +
        "2226 NotDoubleVerticalBar npar nparallel nshortparallel nspar;2227 and wedge;2228 or vee;2229 cap;" +
        "2229+fe00 caps;222a cup;222a+fe00 cups;222b Integral int;222c Int;222d iiint tint;" +
        "222e ContourIntegral conint oint;222f Conint DoubleContourIntegral;2230 Cconint;2231 cwint;" +
        "2232 ClockwiseContourIntegral cwconint;2233 CounterClockwiseContourIntegral awconint;" +
        "2234 Therefore there4 therefore;2235 Because becaus because;2236 ratio;2237 Colon Proportion;" +
        "2238 dotminus minusd;223a mDDot;223b homtht;223c Tilde sim thicksim thksim;223c+20d2 nvsim;" +
        "223d backsim bsim;223d+331 race;223e ac mstpos;223e+333 acE;223f acd;2240 VerticalTilde wr wreath;" +
        "2241 NotTilde nsim;2242 EqualTilde eqsim esim;2242+338 NotEqualTilde nesim;2243 TildeEqual sime simeq;" +
        "2244 NotTildeEqual nsime nsimeq;2245 TildeFullEqual cong;2246 simne;2247 NotTildeFullEqual ncong;" +
        "2248 TildeTilde ap approx asymp thickapprox thkap;2249 NotTildeTilde nap napprox;224a ape approxeq;" +
        "224b apid;224b+338 napid;224c backcong bcong;224d CupCap asympeq;224d+20d2 nvap;" +
        "224e Bumpeq HumpDownHump bump;224e+338 NotHumpDownHump nbump;224f HumpEqual bumpe bumpeq;" +
        "224f+338 NotHumpEqual nbumpe;2250 DotEqual doteq esdot;2250+338 nedot;2251 doteqdot eDot;" +
        "2252 efDot fallingdotseq;2253 erDot risingdotseq;2254 Assign colone coloneq;2255 ecolon eqcolon;" +
        "2256 ecir eqcirc;2257 circeq cire;2259 wedgeq;225a veeeq;225c triangleq trie;225f equest questeq;" +
        "2260 NotEqual ne;2261 Congruent equiv;2261+20e5 bnequiv;2262 NotCongruent nequiv;2264 le leq;" +
        "2264+20d2 nvle;2265 GreaterEqual ge geq;2265+20d2 nvge;2266 LessFullEqual lE leqq;2266+338 nlE nleqq;" +
        "2267 GreaterFullEqual gE geqq;2267+338 NotGreaterFullEqual ngE ngeqq;2268 lnE lneqq;" +
        "2268+fe00 lvertneqq lvnE;2269 gnE gneqq;2269+fe00 gvertneqq gvnE;226a Lt NestedLessLess ll;" +
        "226a+338 NotLessLess nLtv;226a+20d2 nLt;226b Gt NestedGreaterGreater gg;226b+338 NotGreaterGreater nGtv;" +
        "226b+20d2 nGt;226c between twixt;226d NotCupCap;226e NotLess nless nlt;226f NotGreater ngt ngtr;" +
        "2270 NotLessEqual nle nleq;2271 NotGreaterEqual nge ngeq;2272 LessTilde lesssim lsim;" +
        "2273 GreaterTilde gsim gtrsim;2274 NotLessTilde nlsim;2275 NotGreaterTilde ngsim;" +
        "2276 LessGreater lessgtr lg;2277 GreaterLess gl gtrless;2278 NotLessGreater ntlg;" +
        "2279 NotGreaterLess ntgl;227a Precedes pr prec;227b Succeeds sc succ;" +
        "227c PrecedesSlantEqual prcue preccurlyeq;227d SucceedsSlantEqual sccue succcurlyeq;" +
        "227e PrecedesTilde precsim prsim;227f SucceedsTilde scsim succsim;227f+338 NotSucceedsTilde;" +
        "2280 NotPrecedes npr nprec;2281 NotSucceeds nsc nsucc;2282 sub subset;2282+20d2 NotSubset nsubset vnsub;" +
        "2283 Superset sup supset;2283+20d2 NotSuperset nsupset vnsup;2284 nsub;2285 nsup;" +
        "2286 SubsetEqual sube subseteq;2287 SupersetEqual supe supseteq;2288 NotSubsetEqual nsube nsubseteq;" +
        "2289 NotSupersetEqual nsupe nsupseteq;228a subne subsetneq;228a+fe00 varsubsetneq vsubne;" +
        "228b supne supsetneq;228b+fe00 varsupsetneq vsupne;228d cupdot;228e UnionPlus uplus;" +
        "228f SquareSubset sqsub sqsubset;228f+338 NotSquareSubset;2290 SquareSuperset sqsup sqsupset;" +
        "2290+338 NotSquareSuperset;2291 SquareSubsetEqual sqsube sqsubseteq;" +
        "2292 SquareSupersetEqual sqsupe sqsupseteq;2293 SquareIntersection sqcap;2293+fe00 sqcaps;" +
        "2294 SquareUnion sqcup;2294+fe00 sqcups;2295 CirclePlus oplus;2296 CircleMinus ominus;" +
        "2297 CircleTimes otimes;2298 osol;2299 CircleDot odot;229a circledcirc ocir;229b circledast oast;" +
        "229d circleddash odash;229e boxplus plusb;229f boxminus minusb;22a0 boxtimes timesb;" +
        "22a1 dotsquare sdotb;22a2 RightTee vdash;22a3 LeftTee dashv;22a4 DownTee top;22a5 UpTee bot bottom perp;" +
        "22a7 models;22a8 DoubleRightTee vDash;22a9 Vdash;22aa Vvdash;22ab VDash;22ac nvdash;22ad nvDash;" +
        "22ae nVdash;22af nVDash;22b0 prurel;22b2 LeftTriangle vartriangleleft vltri;" +
        "22b3 RightTriangle vartriangleright vrtri;22b4 LeftTriangleEqual ltrie trianglelefteq;22b4+20d2 nvltrie;" +
        "22b5 RightTriangleEqual rtrie trianglerighteq;22b5+20d2 nvrtrie;22b6 origof;22b7 imof;" +
        "22b8 multimap mumap;22b9 hercon;22ba intcal intercal;22bb veebar;22bd barvee;22be angrtvb;22bf lrtri;" +
        "22c0 Wedge bigwedge xwedge;22c1 Vee bigvee xvee;22c2 Intersection bigcap xcap;22c3 Union bigcup xcup;" +
        "22c4 Diamond diam diamond;22c5 sdot;22c6 Star sstarf;22c7 divideontimes divonx;22c8 bowtie;22c9 ltimes;" +
        "22ca rtimes;22cb leftthreetimes lthree;22cc rightthreetimes rthree;22cd backsimeq bsime;" +
        "22ce curlyvee cuvee;22cf curlywedge cuwed;22d0 Sub Subset;22d1 Sup Supset;22d2 Cap;22d3 Cup;" +
        "22d4 fork pitchfork;22d5 epar;22d6 lessdot ltdot;22d7 gtdot gtrdot;22d8 Ll;22d8+338 nLl;22d9 Gg ggg;" +
        "22d9+338 nGg;22da LessEqualGreater leg lesseqgtr;22da+fe00 lesg;22db GreaterEqualLess gel gtreqless;" +
        "22db+fe00 gesl;22de cuepr curlyeqprec;22df cuesc curlyeqsucc;22e0 NotPrecedesSlantEqual nprcue;" +
        "22e1 NotSucceedsSlantEqual nsccue;22e2 NotSquareSubsetEqual nsqsube;22e3 NotSquareSupersetEqual nsqsupe;" +
        "22e6 lnsim;22e7 gnsim;22e8 precnsim prnsim;22e9 scnsim succnsim;" +
        "22ea NotLeftTriangle nltri ntriangleleft;22eb NotRightTriangle nrtri ntriangleright;" +
        "22ec NotLeftTriangleEqual nltrie ntrianglelefteq;22ed NotRightTriangleEqual nrtrie ntrianglerighteq;" +
        "22ee vellip;22ef ctdot;22f0 utdot;22f1 dtdot;22f2 disin;22f3 isinsv;22f4 isins;22f5 isindot;" +
        "22f5+338 notindot;22f6 notinvc;22f7 notinvb;22f9 isinE;22f9+338 notinE;22fa nisd;22fb xnis;22fc nis;" +
        "22fd notnivc;22fe notnivb;2305 barwed barwedge;2306 Barwed doublebarwedge;2308 LeftCeiling lceil;" +
        "2309 RightCeiling rceil;230a LeftFloor lfloor;230b RightFloor rfloor;230c drcrop;230d dlcrop;" +
        "230e urcrop;230f ulcrop;2310 bnot;2312 profline;2313 profsurf;2315 telrec;2316 target;" +
        "231c ulcorn ulcorner;231d urcorn urcorner;231e dlcorn llcorner;231f drcorn lrcorner;2322 frown sfrown;" +
        "2323 smile ssmile;232d cylcty;232e profalar;2336 topbot;233d ovbar;233f solbar;237c angzarr;" +
        "23b0 lmoust lmoustache;23b1 rmoust rmoustache;23b4 OverBracket tbrk;23b5 UnderBracket bbrk;" +
        "23b6 bbrktbrk;23dc OverParenthesis;23dd UnderParenthesis;23de OverBrace;23df UnderBrace;23e2 trpezium;" +
        "23e7 elinters;2423 blank;24c8 circledS oS;2500 HorizontalLine boxh;2502 boxv;250c boxdr;2510 boxdl;" +
        "2514 boxur;2518 boxul;251c boxvr;2524 boxvl;252c boxhd;2534 boxhu;253c boxvh;2550 boxH;2551 boxV;" +
        "2552 boxdR;2553 boxDr;2554 boxDR;2555 boxdL;2556 boxDl;2557 boxDL;2558 boxuR;2559 boxUr;255a boxUR;" +
        "255b boxuL;255c boxUl;255d boxUL;255e boxvR;255f boxVr;2560 boxVR;2561 boxvL;2562 boxVl;2563 boxVL;" +
        "2564 boxHd;2565 boxhD;2566 boxHD;2567 boxHu;2568 boxhU;2569 boxHU;256a boxvH;256b boxVh;256c boxVH;" +
        "2580 uhblk;2584 lhblk;2588 block;2591 blk14;2592 blk12;2593 blk34;25a1 Square squ square;" +
        "25aa FilledVerySmallSquare blacksquare squarf squf;25ab EmptyVerySmallSquare;25ad rect;25ae marker;" +
        "25b1 fltns;25b3 bigtriangleup xutri;25b4 blacktriangle utrif;25b5 triangle utri;" +
        "25b8 blacktriangleright rtrif;25b9 rtri triangleright;25bd bigtriangledown xdtri;" +
        "25be blacktriangledown dtrif;25bf dtri triangledown;25c2 blacktriangleleft ltrif;25c3 ltri triangleleft;" +
        "25ca loz lozenge;25cb cir;25ec tridot;25ef bigcirc xcirc;25f8 ultri;25f9 urtri;25fa lltri;" +
        "25fb EmptySmallSquare;25fc FilledSmallSquare;2605 bigstar starf;2606 star;260e phone;2640 female;" +
        "2642 male;2660 spades spadesuit;2663 clubs clubsuit;2665 hearts heartsuit;2666 diamondsuit diams;" +
        "266a sung;266d flat;266e natur natural;266f sharp;2713 check checkmark;2717 cross;2720 malt maltese;" +
        "2736 sext;2758 VerticalSeparator;2772 lbbrk;2773 rbbrk;27c8 bsolhsub;27c9 suphsol;" +
        "27e6 LeftDoubleBracket lobrk;27e7 RightDoubleBracket robrk;27e8 LeftAngleBracket lang langle;" +
        "27e9 RightAngleBracket rang rangle;27ea Lang;27eb Rang;27ec loang;27ed roang;" +
        "27f5 LongLeftArrow longleftarrow xlarr;27f6 LongRightArrow longrightarrow xrarr;" +
        "27f7 LongLeftRightArrow longleftrightarrow xharr;27f8 DoubleLongLeftArrow Longleftarrow xlArr;" +
        "27f9 DoubleLongRightArrow Longrightarrow xrArr;27fa DoubleLongLeftRightArrow Longleftrightarrow xhArr;" +
        "27fc longmapsto xmap;27ff dzigrarr;2902 nvlArr;2903 nvrArr;2904 nvHarr;2905 Map;290c lbarr;" +
        "290d bkarow rbarr;290e lBarr;290f dbkarow rBarr;2910 RBarr drbkarow;2911 DDotrahd;2912 UpArrowBar;" +
        "2913 DownArrowBar;2916 Rarrtl;2919 latail;291a ratail;291b lAtail;291c rAtail;291d larrfs;291e rarrfs;" +
        "291f larrbfs;2920 rarrbfs;2923 nwarhk;2924 nearhk;2925 hksearow searhk;2926 hkswarow swarhk;2927 nwnear;" +
        "2928 nesear toea;2929 seswar tosa;292a swnwar;2933 rarrc;2933+338 nrarrc;2935 cudarrr;2936 ldca;" +
        "2937 rdca;2938 cudarrl;2939 larrpl;293c curarrm;293d cularrp;2945 rarrpl;2948 harrcir;2949 Uarrocir;" +
        "294a lurdshar;294b ldrushar;294e LeftRightVector;294f RightUpDownVector;2950 DownLeftRightVector;" +
        "2951 LeftUpDownVector;2952 LeftVectorBar;2953 RightVectorBar;2954 RightUpVectorBar;" +
        "2955 RightDownVectorBar;2956 DownLeftVectorBar;2957 DownRightVectorBar;2958 LeftUpVectorBar;" +
        "2959 LeftDownVectorBar;295a LeftTeeVector;295b RightTeeVector;295c RightUpTeeVector;" +
        "295d RightDownTeeVector;295e DownLeftTeeVector;295f DownRightTeeVector;2960 LeftUpTeeVector;" +
        "2961 LeftDownTeeVector;2962 lHar;2963 uHar;2964 rHar;2965 dHar;2966 luruhar;2967 ldrdhar;2968 ruluhar;" +
        "2969 rdldhar;296a lharul;296b llhard;296c rharul;296d lrhard;296e UpEquilibrium udhar;" +
        "296f ReverseUpEquilibrium duhar;2970 RoundImplies;2971 erarr;2972 simrarr;2973 larrsim;2974 rarrsim;" +
        "2975 rarrap;2976 ltlarr;2978 gtrarr;2979 subrarr;297b suplarr;297c lfisht;297d rfisht;297e ufisht;" +
        "297f dfisht;2985 lopar;2986 ropar;298b lbrke;298c rbrke;298d lbrkslu;298e rbrksld;298f lbrksld;" +
        "2990 rbrkslu;2991 langd;2992 rangd;2993 lparlt;2994 rpargt;2995 gtlPar;2996 ltrPar;299a vzigzag;" +
        "299c vangrt;299d angrtvbd;29a4 ange;29a5 range;29a6 dwangle;29a7 uwangle;29a8 angmsdaa;29a9 angmsdab;" +
        "29aa angmsdac;29ab angmsdad;29ac angmsdae;29ad angmsdaf;29ae angmsdag;29af angmsdah;29b0 bemptyv;" +
        "29b1 demptyv;29b2 cemptyv;29b3 raemptyv;29b4 laemptyv;29b5 ohbar;29b6 omid;29b7 opar;29b9 operp;" +
        "29bb olcross;29bc odsold;29be olcir;29bf ofcir;29c0 olt;29c1 ogt;29c2 cirscir;29c3 cirE;29c4 solb;" +
        "29c5 bsolb;29c9 boxbox;29cd trisb;29ce rtriltri;29cf LeftTriangleBar;29cf+338 NotLeftTriangleBar;" +
        "29d0 RightTriangleBar;29d0+338 NotRightTriangleBar;29dc iinfin;29dd infintie;29de nvinfin;29e3 eparsl;" +
        "29e4 smeparsl;29e5 eqvparsl;29eb blacklozenge lozf;29f4 RuleDelayed;29f6 dsol;2a00 bigodot xodot;" +
        "2a01 bigoplus xoplus;2a02 bigotimes xotime;2a04 biguplus xuplus;2a06 bigsqcup xsqcup;2a0c iiiint qint;" +
        "2a0d fpartint;2a10 cirfnint;2a11 awint;2a12 rppolint;2a13 scpolint;2a14 npolint;2a15 pointint;" +
        "2a16 quatint;2a17 intlarhk;2a22 pluscir;2a23 plusacir;2a24 simplus;2a25 plusdu;2a26 plussim;" +
        "2a27 plustwo;2a29 mcomma;2a2a minusdu;2a2d loplus;2a2e roplus;2a2f Cross;2a30 timesd;2a31 timesbar;" +
        "2a33 smashp;2a34 lotimes;2a35 rotimes;2a36 otimesas;2a37 Otimes;2a38 odiv;2a39 triplus;2a3a triminus;" +
        "2a3b tritime;2a3c intprod iprod;2a3f amalg;2a40 capdot;2a42 ncup;2a43 ncap;2a44 capand;2a45 cupor;" +
        "2a46 cupcap;2a47 capcup;2a48 cupbrcap;2a49 capbrcup;2a4a cupcup;2a4b capcap;2a4c ccups;2a4d ccaps;" +
        "2a50 ccupssm;2a53 And;2a54 Or;2a55 andand;2a56 oror;2a57 orslope;2a58 andslope;2a5a andv;2a5b orv;" +
        "2a5c andd;2a5d ord;2a5f wedbar;2a66 sdote;2a6a simdot;2a6d congdot;2a6d+338 ncongdot;2a6e easter;" +
        "2a6f apacir;2a70 apE;2a70+338 napE;2a71 eplus;2a72 pluse;2a73 Esim;2a74 Colone;2a75 Equal;" +
        "2a77 ddotseq eDDot;2a78 equivDD;2a79 ltcir;2a7a gtcir;2a7b ltquest;2a7c gtquest;" +
        "2a7d LessSlantEqual leqslant les;2a7d+338 NotLessSlantEqual nleqslant nles;" +
        "2a7e GreaterSlantEqual geqslant ges;2a7e+338 NotGreaterSlantEqual ngeqslant nges;2a7f lesdot;" +
        "2a80 gesdot;2a81 lesdoto;2a82 gesdoto;2a83 lesdotor;2a84 gesdotol;2a85 lap lessapprox;" +
        "2a86 gap gtrapprox;2a87 lne lneq;2a88 gne gneq;2a89 lnap lnapprox;2a8a gnap gnapprox;" +
        "2a8b lEg lesseqqgtr;2a8c gEl gtreqqless;2a8d lsime;2a8e gsime;2a8f lsimg;2a90 gsiml;2a91 lgE;2a92 glE;" +
        "2a93 lesges;2a94 gesles;2a95 els eqslantless;2a96 egs eqslantgtr;2a97 elsdot;2a98 egsdot;2a99 el;" +
        "2a9a eg;2a9d siml;2a9e simg;2a9f simlE;2aa0 simgE;2aa1 LessLess;2aa1+338 NotNestedLessLess;" +
        "2aa2 GreaterGreater;2aa2+338 NotNestedGreaterGreater;2aa4 glj;2aa5 gla;2aa6 ltcc;2aa7 gtcc;2aa8 lescc;" +
        "2aa9 gescc;2aaa smt;2aab lat;2aac smte;2aac+fe00 smtes;2aad late;2aad+fe00 lates;2aae bumpE;" +
        "2aaf PrecedesEqual pre preceq;2aaf+338 NotPrecedesEqual npre npreceq;2ab0 SucceedsEqual sce succeq;" +
        "2ab0+338 NotSucceedsEqual nsce nsucceq;2ab3 prE;2ab4 scE;2ab5 precneqq prnE;2ab6 scnE succneqq;" +
        "2ab7 prap precapprox;2ab8 scap succapprox;2ab9 precnapprox prnap;2aba scnap succnapprox;2abb Pr;2abc Sc;" +
        "2abd subdot;2abe supdot;2abf subplus;2ac0 supplus;2ac1 submult;2ac2 supmult;2ac3 subedot;2ac4 supedot;" +
        "2ac5 subE subseteqq;2ac5+338 nsubE nsubseteqq;2ac6 supE supseteqq;2ac6+338 nsupE nsupseteqq;2ac7 subsim;" +
        "2ac8 supsim;2acb subnE subsetneqq;2acb+fe00 varsubsetneqq vsubnE;2acc supnE supsetneqq;" +
        "2acc+fe00 varsupsetneqq vsupnE;2acf csub;2ad0 csup;2ad1 csube;2ad2 csupe;2ad3 subsup;2ad4 supsub;" +
        "2ad5 subsub;2ad6 supsup;2ad7 suphsub;2ad8 supdsub;2ad9 forkv;2ada topfork;2adb mlcp;" +
        "2ae4 Dashv DoubleLeftTee;2ae6 Vdashl;2ae7 Barv;2ae8 vBar;2ae9 vBarv;2aeb Vbar;2aec Not;2aed bNot;" +
        "2aee rnmid;2aef cirmid;2af0 midcir;2af1 topcir;2af2 nhpar;2af3 parsim;2afd parsl;2afd+20e5 nparsl;" +
        "fb00 fflig;fb01 filig;fb02 fllig;fb03 ffilig;fb04 ffllig;1d49c Ascr;1d49e Cscr;1d49f Dscr;1d4a2 Gscr;" +
        "1d4a5 Jscr;1d4a6 Kscr;1d4a9 Nscr;1d4aa Oscr;1d4ab Pscr;1d4ac Qscr;1d4ae Sscr;1d4af Tscr;1d4b0 Uscr;" +
        "1d4b1 Vscr;1d4b2 Wscr;1d4b3 Xscr;1d4b4 Yscr;1d4b5 Zscr;1d4b6 ascr;1d4b7 bscr;1d4b8 cscr;1d4b9 dscr;" +
        "1d4bb fscr;1d4bd hscr;1d4be iscr;1d4bf jscr;1d4c0 kscr;1d4c1 lscr;1d4c2 mscr;1d4c3 nscr;1d4c5 pscr;" +
        "1d4c6 qscr;1d4c7 rscr;1d4c8 sscr;1d4c9 tscr;1d4ca uscr;1d4cb vscr;1d4cc wscr;1d4cd xscr;1d4ce yscr;" +
        "1d4cf zscr;1d504 Afr;1d505 Bfr;1d507 Dfr;1d508 Efr;1d509 Ffr;1d50a Gfr;1d50d Jfr;1d50e Kfr;1d50f Lfr;" +
        "1d510 Mfr;1d511 Nfr;1d512 Ofr;1d513 Pfr;1d514 Qfr;1d516 Sfr;1d517 Tfr;1d518 Ufr;1d519 Vfr;1d51a Wfr;" +
        "1d51b Xfr;1d51c Yfr;1d51e afr;1d51f bfr;1d520 cfr;1d521 dfr;1d522 efr;1d523 ffr;1d524 gfr;1d525 hfr;" +
        "1d526 ifr;1d527 jfr;1d528 kfr;1d529 lfr;1d52a mfr;1d52b nfr;1d52c ofr;1d52d pfr;1d52e qfr;1d52f rfr;" +
        "1d530 sfr;1d531 tfr;1d532 ufr;1d533 vfr;1d534 wfr;1d535 xfr;1d536 yfr;1d537 zfr;1d538 Aopf;1d539 Bopf;" +
        "1d53b Dopf;1d53c Eopf;1d53d Fopf;1d53e Gopf;1d540 Iopf;1d541 Jopf;1d542 Kopf;1d543 Lopf;1d544 Mopf;" +
        "1d546 Oopf;1d54a Sopf;1d54b Topf;1d54c Uopf;1d54d Vopf;1d54e Wopf;1d54f Xopf;1d550 Yopf;1d552 aopf;" +
        "1d553 bopf;1d554 copf;1d555 dopf;1d556 eopf;1d557 fopf;1d558 gopf;1d559 hopf;1d55a iopf;1d55b jopf;" +
        "1d55c kopf;1d55d lopf;1d55e mopf;1d55f nopf;1d560 oopf;1d561 popf;1d562 qopf;1d563 ropf;1d564 sopf;" +
        "1d565 topf;1d566 uopf;1d567 vopf;1d568 wopf;1d569 xopf;1d56a yopf;1d56b zopf";
    var ENTITIES = null;
    // Windows' characters under numbers that stand for nothing else.
    var FROM_128 = "€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ";

    function namedEntity(name) {
        if (!ENTITIES) {
            ENTITIES = Object.create(null);
            ENTITY_NAMES.split(";").forEach(function (entry) {
                var names = entry.split(" ");
                var text = names[0].split("+").map(function (code) {
                    return String.fromCodePoint(parseInt(code, 16));
                }).join("");
                for (var i = 1; i < names.length; i++) {
                    ENTITIES[names[i]] = text;
                }
            });
        }
        return ENTITIES[name];
    }

    var ENTITY = /&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);/g;

    function decodeEntities(value) {
        return value.replace(ENTITY,
            function (whole, body) {
                if (body.charAt(0) === "#") {
                    var code = body.charAt(1) === "x" || body.charAt(1) === "X"
                        ? parseInt(body.slice(2), 16)
                        : parseInt(body.slice(1), 10);
                    if (!isFinite(code) || code <= 0 || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) {
                        return "\uFFFD";
                    }
                    if (code >= 128 && code < 160) {
                        return FROM_128.charAt(code - 128);
                    }
                    try {
                        return String.fromCodePoint(code);
                    } catch (range) {
                        return "\uFFFD";
                    }
                }
                return namedEntity(body) || whole;
            });
    }

    // ------------------------------------------------------------------
    // HTML -> plain text (port of the Python HTMLParser extractor)
    // ------------------------------------------------------------------

    var BLOCK_TAGS = {};
    "address article aside blockquote div dl fieldset footer form h1 h2 h3 h4 h5 h6 header hr li main nav ol p pre section table td th tr ul"
        .split(" ").forEach(function (tag) { BLOCK_TAGS[tag] = true; });

    function tagEnd(source, start) {
        // Returns [indexAfterGt, selfClosing], honouring quoted attributes.
        var quote = null;
        for (var i = start; i < source.length; i++) {
            var ch = source.charAt(i);
            if (quote) {
                if (ch === quote) quote = null;
            } else if (ch === "\"" || ch === "'") {
                quote = ch;
            } else if (ch === ">") {
                return [i + 1, source.charAt(i - 1) === "/"];
            }
        }
        return [source.length, false];
    }

    var TAG_NAME = /^<\/?([a-zA-Z][^\s/>]*)/;

    // Raised and lowered text. Characters that every font has are used
    // directly, so "10<sup>-3</sup>" is right on an option button too; anything
    // else is written "x^(a+b)" or "f_(ck)" and marked, and the card screen
    // draws it raised or lowered. Port of _script_text.
    function scriptTable(from, to) {
        var table = Object.create(null);
        for (var i = 0; i < from.length; i++) {
            table[from.charAt(i)] = to.charAt(i);
        }
        return table;
    }
    var SUPERSCRIPT = scriptTable("0123456789+-\u2212\u2013=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁻⁼⁽⁾ⁿⁱ");
    var SUBSCRIPT = scriptTable("0123456789+-\u2212\u2013=()", "₀₁₂₃₄₅₆₇₈₉₊₋₋₋₌₍₎");
    var RAISED_AS_IS = /^(?:st|nd|rd|th|TM|[®©™°′″*]+|[\[(（〔【].*[\])）〕】])$/;
    var MAX_SCRIPT = 20;

    function scriptText(kind, content) {
        var chars = Array.from(content);
        if (!chars.length || chars.length > MAX_SCRIPT || content.indexOf("\n") >= 0) {
            return [content, null];
        }
        if (kind === "sup" && (content === "o" || content === "O" || content === "○")) {
            return ["°", null];
        }
        var table = kind === "sup" ? SUPERSCRIPT : SUBSCRIPT;
        if (chars.every(function (char) { return char in table; })) {
            return [chars.map(function (char) { return table[char]; }).join(""), null];
        }
        if (kind === "sup" && RAISED_AS_IS.test(content)) {
            return [content, "sup"];
        }
        return [(kind === "sup" ? "^" : "_") + (chars.length === 1 ? content : "(" + content + ")"), kind];
    }

    // What a deck's author made stand out: bold, underlined, coloured or
    // highlighted. E-ink has no colours, so all of it becomes bold.
    function wordSet(words) {
        var set = Object.create(null);
        words.split(" ").forEach(function (word) { set[word] = true; });
        return set;
    }
    var STYLE_TAGS = wordSet("b strong u ins mark font span em i a div p");
    var BOLD_TAGS = wordSet("b strong u ins mark");
    var PLAIN_COLOURS = wordSet("black white gray grey silver dimgray dimgrey darkgray darkgrey " +
        "lightgray lightgrey gainsboro whitesmoke snow ivory inherit initial unset revert " +
        "currentcolor transparent none windowtext canvastext window");
    // Text pasted from a web page brings its near-black; only a real colour
    // counts.
    var COLOUR_SPREAD = 60;

    // ------------------------------------------------------------------
    // Formulas -> plain characters (port of tools/kindle_math.py; the reasons
    // are told there)
    // ------------------------------------------------------------------

    function wordTable(pairs) {
        var table = Object.create(null);
        for (var i = 0; i + 1 < pairs.length; i += 2) {
            table[pairs[i]] = pairs[i + 1];
        }
        return table;
    }

    var SYMBOLS = wordTable((
        "alpha α beta β gamma γ delta δ epsilon ε varepsilon ε zeta ζ eta η theta θ vartheta θ iota ι " +
        "kappa κ lambda λ mu μ nu ν xi ξ omicron ο pi π varpi π rho ρ varrho ρ sigma σ varsigma ς tau τ " +
        "upsilon υ phi φ varphi φ chi χ psi ψ omega ω Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ " +
        "Upsilon Υ Phi Φ Psi Ψ Omega Ω times × div ÷ pm ± mp ∓ cdot · centerdot · ast * star ⋆ bullet • " +
        "circ ∘ degree ° oplus ⊕ otimes ⊗ leq ≤ le ≤ leqslant ≤ geq ≥ ge ≥ geqslant ≥ lt < gt > neq ≠ ne ≠ " +
        "approx ≈ approxeq ≈ thickapprox ≈ equiv ≡ cong ≅ sim ~ thicksim ~ simeq ≃ propto ∝ ll ≪ gg ≫ " +
        "doteq ≐ leqq ≤ geqq ≥ lesssim ≲ gtrsim ≳ prec ≺ succ ≻ rightarrow → to → longrightarrow → " +
        "leftarrow ← gets ← longleftarrow ← leftrightarrow ↔ longleftrightarrow ↔ Rightarrow ⇒ " +
        "Longrightarrow ⇒ implies ⇒ Leftarrow ⇐ Longleftarrow ⇐ impliedby ⇐ Leftrightarrow ⇔ " +
        "Longleftrightarrow ⇔ iff ⇔ uparrow ↑ downarrow ↓ updownarrow ↕ mapsto ↦ nearrow ↗ searrow ↘ " +
        "rightleftharpoons ⇌ in ∈ notin ∉ ni ∋ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ nsubseteq ⊈ cup ∪ " +
        "cap ∩ setminus \\ emptyset ∅ varnothing ∅ forall ∀ exists ∃ nexists ∄ neg ¬ lnot ¬ land ∧ wedge ∧ " +
        "lor ∨ vee ∨ therefore ∴ because ∵ infty ∞ partial ∂ nabla ∇ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ angle ∠ " +
        "measuredangle ∠ perp ⊥ parallel ∥ mid | nmid ∤ triangle △ square □ Box □ blacksquare ■ diamond ◇ " +
        "checkmark ✓ prime ′ dagger † ddagger ‡ surd √ backslash \\ ldots … dots … cdots ⋯ dotsb ⋯ dotsc … " +
        "vdots ⋮ ddots ⋱ langle ⟨ rangle ⟩ lfloor ⌊ rfloor ⌋ lceil ⌈ rceil ⌉ lbrace { rbrace } lbrack [ " +
        "rbrack ] vert | lvert | rvert | Vert ‖ lVert ‖ rVert ‖ colon : sum ∑ prod ∏ coprod ∐ int ∫ iint ∬ " +
        "iiint ∭ oint ∮ bigcup ⋃ bigcap ⋂ bigoplus ⊕ bigvee ⋁ bigwedge ⋀ S § P ¶ pounds £ yen ¥ euro € " +
        "copyright © textdegree ° textmu μ textpm ± texttimes × diameter ⌀ smile ⌣ frown ⌢ top ⊤ bot ⊥ " +
        "vdash ⊢ models ⊨"
    ).split(" "));
    var BIG = "∑∏∐∫∬∭∮⋃⋂⋁⋀";
    var BLACKBOARD = wordTable("N ℕ R ℝ Z ℤ Q ℚ C ℂ P ℙ H ℍ E 𝔼".split(" "));
    var FUNCTIONS = wordSet("sin cos tan cot sec csc arcsin arccos arctan sinh cosh tanh coth log ln lg exp max min sup inf lim " +
        "limsup liminf det dim ker deg gcd arg Pr hom");
    var ACCENTS = {
        bar: "\u0304", overline: "\u0304", hat: "\u0302", widehat: "\u0302", tilde: "\u0303",
        widetilde: "\u0303", dot: "\u0307", ddot: "\u0308", vec: "\u20d7", overrightarrow: "\u20d7",
        acute: "\u0301", grave: "\u0300", check: "\u030c", breve: "\u0306",
    };
    var SAID = wordTable("bar overline widehat hat widetilde tilde overrightarrow vec".split(" "));
    var FRACTIONS = wordSet("frac dfrac tfrac cfrac");
    var FONTS = wordSet("mathrm mathit mathsf mathtt mathcal mathscr mathfrak mathnormal");
    var BOLD_MATH = wordSet("mathbf boldsymbol bm pmb");
    var WORDS = wordSet("text textrm textnormal mbox hbox textsf texttt textit textup emph");
    var SPACES = wordSet("quad qquad enspace thinspace medspace thickspace space nbsp");
    var IGNORED = wordSet(
        "boxed cancel bcancel xcancel overbrace " +
        "underbrace ce displaystyle textstyle scriptstyle scriptscriptstyle limits nolimits left right middle " +
        "big Big bigg Bigg bigl bigr bigm Bigl Bigr Bigm biggl biggr Biggl Biggr rm it bf sf tt cal nonumber " +
        "notag hline hfill strut mathstrut allowbreak nobreak relax small large normalsize centering"
    );
    var IGNORED_WITH_ARGUMENT = wordSet("color textcolor label cline phantom hphantom vphantom end");
    var MATRICES = wordTable("matrix [] smallmatrix [] bmatrix [] pmatrix () Bmatrix {} vmatrix || Vmatrix ‖‖".split(" "));
    var WITH_COLUMNS = wordSet("array tabular alignat alignedat");
    var WITH_STAR = wordSet("operatorname tag hspace vspace");

    var BLANK = " \t\r\n\f\u000b\u00a0\u3000";
    var BINARY = "+-*±∓×÷";
    var RELATIONS = "=<>≤≥≠≈≡≅~≃∝≪≫≐≲≳≺≻→←↔⇒⇐⇔↦⇌∈∉∋⊂⊃⊆⊇⊈";
    var OPENING = "([{⟨⌊⌈|‖,;:，；：、（";
    var CLOSING = ")]}⟩⌋⌉|‖,.;:!?%′°，。；：、）";
    var AFTER_ALL = "!′";
    var COMPOUND = " \n·/,;⊕⊗∪∩∧∨∘⋆" + BINARY + RELATIONS;
    var DIGITS = "0123456789.";
    var SAME = wordTable("− - ⋅ · ∗ *".split(" "));
    var RAISED = scriptTable("0123456789+-=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ");
    var LOWERED = scriptTable("0123456789+-=()", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎");
    var DEEPEST = 60;
    var LONGEST_FORMULA = 10000;

    // Pieces of a formula are [kind, text, HTML].
    function atom(text, kind) {
        return [kind || "atom", text, text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")];
    }

    function symbol(char) {
        if (BINARY.indexOf(char) >= 0) {
            return atom(char, "binary");
        }
        if (RELATIONS.indexOf(char) >= 0) {
            return atom(char, "relation");
        }
        return atom(char, BIG.indexOf(char) >= 0 ? "word" : "atom");
    }

    // Whether all characters of `text` are among `chars`, or one of them is.
    function allIn(text, chars) {
        return Array.from(text).every(function (char) { return chars.indexOf(char) >= 0; });
    }
    function anyIn(text, chars) {
        return Array.from(text).some(function (char) { return chars.indexOf(char) >= 0; });
    }
    function trimSpaces(text) {
        return text.replace(/^ +| +$/g, "");
    }
    function firstOf(text) {
        return Array.from(text.slice(0, 2))[0] || "";
    }
    function lastOf(text) {
        var end = Array.from(text.slice(-2));
        return end[end.length - 1] || "";
    }

    function lastSolid(piece) {
        return lastOf(piece.replace(/ +$/, ""));
    }

    function bracketed(text) {
        if (text.charAt(0) !== "(" || text.charAt(text.length - 1) !== ")") {
            return false;
        }
        var depth = 0;
        for (var i = 0; i < text.length; i++) {
            depth += (text.charAt(i) === "(") - (text.charAt(i) === ")");
            if (depth === 0) {
                return i === text.length - 1;
            }
        }
        return false;
    }

    function isScript(item) { return item[0] === "script"; }
    function isAtom(item) { return item[0] === "atom"; }

    function oneThing(items) {
        return items.slice(1).every(isScript) || items.every(function (item) { return allIn(item[1], DIGITS); });
    }

    function half(items, lower) {
        var part = joined(items);
        if (bracketed(part[1]) || (!anyIn(part[1], COMPOUND) && (!lower || oneThing(items)))) {
            return part;
        }
        return [part[0], "(" + part[1] + ")", "(" + part[2] + ")"];
    }

    function joined(items, tight) {
        var text = "";
        var markup = "";
        var solid = "";
        var pending = false;
        var operators = BINARY + RELATIONS;

        function touches(at) {
            if (at >= items.length) {
                return false;
            }
            var kind = items[at][0];
            if (kind === "relation" || kind === "binary" || kind === "space" || kind === "break") {
                return false;
            }
            var first = firstOf(items[at][1]);
            return kind !== "atom" || (first !== "" && (AFTER_ALL.indexOf(first) >= 0 || (CLOSING + " \n").indexOf(first) < 0));
        }

        items.forEach(function (item, at) {
            var kind = item[0], piece = item[1], source = item[2];
            if (!piece) {
                return;
            }
            var last = lastOf(text);
            var attached = last !== "" && !pending && (" \n" + OPENING + operators).indexOf(last) < 0;
            var apart = last === "" || last === " " || last === "\n";
            if (kind === "space") {
                pending = false;
                if (!apart) {
                    text += " ";
                    markup += " ";
                }
                return;
            }
            if ((kind === "relation" || kind === "binary") && !tight) {
                pending = false;
                if (kind === "relation" || attached ||
                        (last === " " && solid !== "" && (OPENING + operators).indexOf(solid) < 0)) {
                    if (!apart) {
                        piece = " " + piece;
                        source = " " + source;
                    }
                    piece += " ";
                    source += " ";
                }
                text += piece;
                markup += source;
                solid = lastSolid(piece);
                return;
            }
            if (kind === "fraction" || kind === "root") {
                if (kind === "fraction" && allIn(piece, DIGITS + "/") && last !== "" && DIGITS.indexOf(last) >= 0 && !tight) {
                    piece = " " + piece;
                    source = " " + source;
                } else if (touches(at + 1) || (attached && (kind === "fraction" || piece.charAt(0) !== "√"))) {
                    piece = "(" + piece + ")";
                    source = "(" + source + ")";
                }
            }
            if (pending && kind !== "script") {
                pending = false;
                if ((CLOSING + " ·/").indexOf(firstOf(piece)) < 0 && (kind !== "atom" || "([{".indexOf(firstOf(piece)) < 0)) {
                    piece = " " + piece;
                    source = " " + source;
                }
            }
            if (kind === "word") {
                if (attached && BIG.indexOf(piece) < 0) {
                    piece = " " + piece;
                    source = " " + source;
                }
                pending = !tight;
            }
            text += piece;
            markup += source;
            solid = lastSolid(piece) || solid;
        });
        return ["atom", text, markup];
    }

    function script(kind, items) {
        var text = trimSpaces(joined(items, true)[1].replace(/\n/g, " "));
        if (!text) {
            return atom("");
        }
        if (kind === "sup") {
            if (/^′+$/.test(text)) {
                return atom(text);
            }
            if (text === "∘" || text === "°") {
                return atom("°");
            }
        }
        var table = kind === "sup" ? RAISED : LOWERED;
        var chars = Array.from(text);
        var flat;
        if (chars.every(function (char) { return char in table; })) {
            flat = chars.map(function (char) { return table[char]; }).join("");
        } else {
            flat = (kind === "sup" ? "^" : "_") + (chars.length === 1 ? text : "(" + text + ")");
        }
        if (chars.length > MAX_SCRIPT) {
            return ["script", flat, atom(flat)[2]];
        }
        return ["script", flat, "<" + kind + ">" + atom(text)[2] + "</" + kind + ">"];
    }

    function MathParser(source, depth) {
        this.source = Array.from(source);
        this.at = 0;
        this.depth = depth || 0;
    }

    MathParser.prototype = {
        char: function () { return this.source[this.at] || ""; },

        blank: function () { return this.char() !== "" && BLANK.indexOf(this.char()) >= 0; },

        skipBlanks: function () {
            while (this.blank()) {
                this.at += 1;
            }
        },

        command: function () {
            this.at += 1;
            var name = "";
            while (/^[A-Za-z]$/.test(this.char())) {
                name += this.char();
                this.at += 1;
            }
            if (!name) {
                name = this.char();
                this.at += 1;
                return name;
            }
            if (name in WITH_STAR && this.char() === "*") {
                this.at += 1;
            }
            return name;
        },

        raw: function () {
            this.skipBlanks();
            if (this.char() !== "{") {
                this.at += 1;
                return this.source[this.at - 1] || "";
            }
            var depth = 0;
            var start = this.at + 1;
            while (this.char()) {
                var char = this.char();
                this.at += char === "\\" ? 2 : 1;
                depth += (char === "{") - (char === "}");
                if (depth === 0) {
                    return this.source.slice(start, this.at - 1).join("");
                }
            }
            return this.source.slice(start).join("");
        },

        option: function () {
            if (this.char() !== "[") {
                return "";
            }
            var end = this.source.indexOf("]", this.at);
            if (end < 0) {
                return "";
            }
            var found = this.source.slice(this.at + 1, end).join("");
            this.at = end + 1;
            return found;
        },

        deeper: function () {
            this.depth += 1;
            if (this.depth > DEEPEST) {
                throw new RangeError("too deep");
            }
        },

        argument: function () {
            this.skipBlanks();
            if (this.char() === "{") {
                this.at += 1;
                return this.sequence("}");
            }
            if (this.char() === "}" || this.char() === "&" || this.char() === "") {
                return [];
            }
            this.deeper();
            var items = this.next();
            this.depth -= 1;
            return items;
        },

        words: function () {
            return this.raw().replace(/\\([A-Za-z]+|[\s\S])|[{}$]/g, function (whole, name) {
                return name && !/^[A-Za-z]/.test(name) ? name : SYMBOLS[name] || "";
            }).replace(/[ \t\r\n\f\u000b\u00a0\u3000~]+/g, " ");
        },

        sequence: function (until) {
            this.deeper();
            var items = [];
            while (this.char()) {
                if (this.char() === "}") {
                    this.at += 1;
                    if (until === "}") {
                        break;
                    }
                    continue;
                }
                if (this.char() === "&") {
                    if (until === "cell") {
                        break;
                    }
                    this.at += 1;
                    continue;
                }
                if (until === "cell" && this.char() === "\\" &&
                        /^\\(?:\\|cr(?![A-Za-z])|end(?![A-Za-z]))/.test(this.source.slice(this.at, this.at + 5).join(""))) {
                    break;
                }
                items.push.apply(items, this.next());
            }
            this.depth -= 1;
            return items;
        },

        next: function () {
            var char = this.char();
            if (char === "\\") {
                return this.run(this.command());
            }
            this.at += 1;
            if (char === "{") {
                return this.sequence("}");
            }
            if (BLANK.indexOf(char) >= 0 || char === "$") {
                return [];
            }
            if (char === "~") {
                return [atom(" ", "space")];
            }
            if (char === "'") {
                return [atom("′")];
            }
            if (char === "^" || char === "_") {
                return [script(char === "^" ? "sup" : "sub", this.argument())];
            }
            if (char === "," && this.blank()) {
                return [atom(","), atom(" ", "space")];
            }
            return [symbol(SAME[char] || char)];
        },

        run: function (name) {
            var space = atom(" ", "space");
            var part, first, second;
            if (name in SYMBOLS) {
                return [symbol(SYMBOLS[name])];
            }
            if (name in FUNCTIONS) {
                return [atom(name, "word")];
            }
            if (name in IGNORED) {
                if (name === "left" || name === "right" || name === "middle") {
                    this.skipBlanks();
                    if (this.char() === ".") {
                        this.at += 1;
                    }
                }
                return [];
            }
            if (name in SPACES) {
                return [space];
            }
            if (name in WORDS) {
                return [atom(this.words())];
            }
            if (name in FONTS) {
                part = this.argument();
                return part.every(isAtom) ? [joined(part)] : part;
            }
            if (name === "textbf" || name in BOLD_MATH || name === "underline") {
                part = name === "textbf" ? atom(this.words()) : joined(this.argument());
                var tag = name === "underline" ? "u" : "b";
                return [["atom", part[1], "<" + tag + ">" + part[2] + "</" + tag + ">"]];
            }
            if (name in IGNORED_WITH_ARGUMENT) {
                this.raw();
                return [];
            }
            if (name in FRACTIONS) {
                first = half(this.argument(), false);
                second = half(this.argument(), true);
                return [["fraction", first[1] + "/" + second[1], first[2] + "/" + second[2]]];
            }
            if (Object.prototype.hasOwnProperty.call(ACCENTS, name)) {
                return this.accent(name);
            }
            switch (name) {
            case "hspace": case "vspace": case "mspace":
                this.raw();
                return [space];
            case "sqrt":
                return this.root();
            case "begin":
                return this.table(this.raw().replace(/\*/g, ""));
            case "\\": case "cr": case "newline":
                this.option();
                return [["break", "\n", "<br>"]];
            case "multicolumn": case "multirow":
                this.raw();
                this.raw();
                return [];
            case "operatorname":
                part = joined(this.argument());
                return [["word", part[1], part[2]]];
            case "mathbb":
                return [atom(Array.from(joined(this.argument())[1]).map(function (char) {
                    return BLACKBOARD[char] || char;
                }).join(""))];
            case "overset": case "stackrel": case "underset":
                first = this.argument();
                return this.argument().concat([script(name === "underset" ? "sub" : "sup", first)]);
            case "xrightarrow": case "xleftarrow":
                this.option();
                return [atom(name === "xrightarrow" ? "→" : "←"), script("sup", this.argument())];
            case "binom": case "dbinom": case "tbinom":
                first = joined(this.argument(), true);
                second = joined(this.argument(), true);
                return [["atom", "C(" + first[1] + "," + second[1] + ")", "C(" + first[2] + "," + second[2] + ")"]];
            case "mod": case "bmod":
                return [space, atom("mod"), space];
            case "pmod":
                return [space, atom("("), atom("mod"), space].concat(this.argument(), [atom(")")]);
            case "not":
                part = this.argument();
                return part.length ? [atom((part[0][1] + "\u0338").normalize("NFC"), part[0][0])].concat(part.slice(1)) : [];
            case "tag":
                return [space, atom("(" + this.words() + ")")];
            case ",": case ";": case ":": case ">": case " ": case "\n": case "\t":
                return [space];
            case "": case "!": case "-": case "/": case "(": case ")": case "[": case "]":
                return [];
            }
            return [atom(name === "|" ? "‖" : name)];
        },

        root: function () {
            this.skipBlanks();
            var degree = this.option();
            var inside = this.argument();
            var part = joined(inside);
            var text = part[1], markup = part[2];
            if (!bracketed(text) && (!oneThing(inside) || anyIn(text, COMPOUND))) {
                text = "(" + text + ")";
                markup = "(" + markup + ")";
            }
            var raised = script("sup", new MathParser(degree, this.depth).sequence("end"));
            return [["root", raised[1] + "√" + text, raised[2] + "√" + markup]];
        },

        accent: function (name) {
            var items = this.argument();
            if (!items.length) {
                return [];
            }
            if (Array.from(items[0][1]).length === 1 && items.slice(1).every(isScript)) {
                return [atom((items[0][1] + ACCENTS[name]).normalize("NFC"))].concat(items.slice(1));
            }
            var part = joined(items);
            if ((name === "bar" || name === "overline") && /^[A-Za-z0-9.]+$/.test(part[1])) {
                return [atom(part[1].replace(/[\s\S]/g, "$&\u0305"))];
            }
            name = SAID[name] || name;
            return bracketed(part[1]) ? [["word", name + part[1], name + part[2]]]
                : [["word", name + "(" + part[1] + ")", name + "(" + part[2] + ")"]];
        },

        table: function (name) {
            this.option();
            if (name in WITH_COLUMNS) {
                this.raw();
            }
            var rows = [];
            var row = [];
            for (;;) {
                row.push(this.sequence("cell"));
                if (this.char() === "&") {
                    this.at += 1;
                    continue;
                }
                rows.push(row);
                row = [];
                if (!this.char()) {
                    break;
                }
                if (this.command() === "end") {
                    this.raw();
                    break;
                }
                this.option();
            }
            var brackets = MATRICES[name];
            var between = name === "array" || name === "tabular" ? " | " : brackets || name === "cases" ? " " : "";
            var lines = [];
            rows.forEach(function (cells) {
                var line, empty;
                if (between) {
                    cells = cells.map(function (cell) { return joined(cell); });
                    line = ["atom", cells.map(function (cell) { return cell[1]; }).join(between),
                        cells.map(function (cell) { return cell[2]; }).join(between)];
                    empty = cells.every(function (cell) { return !trimSpaces(cell[1]); });
                } else {
                    line = joined([].concat.apply([], cells));
                    empty = !trimSpaces(line[1]);
                }
                if (!empty) {
                    lines.push(line);
                }
            });
            if (!lines.length) {
                return [];
            }
            var text = lines.map(function (line) { return line[1]; }).join(brackets ? "; " : "\n");
            var markup = lines.map(function (line) { return line[2]; }).join(brackets ? "; " : "<br>");
            if (brackets) {
                return [["atom", brackets.charAt(0) + text + brackets.charAt(1),
                    brackets.charAt(0) + markup + brackets.charAt(1)]];
            }
            if (lines.length === 1) {
                return [["atom", text, markup]];
            }
            return [["break", "\n", "<br>"], ["atom", text, markup], ["break", "\n", "<br>"]];
        },
    };

    // Anki's MathJax, and the older LaTeX in its three forms.
    var OPENED = /\\\(|\\\[|\[\$\]|\[\$\$\]|\[latex\]/;
    var CLOSED_BY = { "\\(": "\\)", "\\[": "\\]", "[$]": "[/$]", "[$$]": "[/$$]", "[latex]": "[/latex]" };
    var AFTER_LABEL = /(?:^|[\s>;])[A-Z][.．、:：]$/;

    // Where each formula starts and ends, and what opens it.
    function formulaSpans(source) {
        var opening = new RegExp(OPENED.source, "g");
        var spans = [];
        var unclosed = Object.create(null);
        var opened;
        while ((opened = opening.exec(source)) !== null) {
            var kind = opened[0];
            if (!unclosed[kind]) {
                var end = source.indexOf(CLOSED_BY[kind], opening.lastIndex);
                if (end < 0) {
                    unclosed[kind] = true;
                } else {
                    opening.lastIndex = end + CLOSED_BY[kind].length;
                    spans.push([opened.index, opening.lastIndex, kind]);
                }
            }
        }
        return spans;
    }

    function hasFormula(source) {
        return OPENED.test(source) && formulaSpans(source).length > 0;
    }

    function replaceFormulas(source, replacement) {
        var result = "";
        var cursor = 0;
        formulaSpans(source).forEach(function (span) {
            result += source.slice(cursor, span[0]) + replacement(span[0], span[1], span[2]);
            cursor = span[1];
        });
        return result + source.slice(cursor);
    }

    // The HTML for what stands between the delimiters, or null.
    function formulaMarkup(source) {
        if (Array.from(source).length > LONGEST_FORMULA) {
            return null;
        }
        source = source.replace(/<\s*\/?\s*(?:br|div|p)\b[^>]*>/gi, " ").replace(/<[a-zA-Z/!][^>]*>/g, "")
            .replace(ENTITY, function (whole) {
                var text = decodeEntities(whole);
                return text === whole && whole.length > 3 ? "\\" + whole : text;
            });
        try {
            return trimSpaces(joined(new MathParser(source).sequence("end"))[2]);
        } catch (error) {
            if (!(error instanceof RangeError)) {
                throw error;
            }
            return null;
        }
    }

    function formulasToHtml(value) {
        if (!OPENED.test(value)) {
            return value;
        }
        return replaceFormulas(value, function (start, end, kind) {
            var markup = formulaMarkup(value.slice(start + kind.length, end - CLOSED_BY[kind].length));
            if (markup === null) {
                return value.slice(start, end);
            }
            if (kind === "\\[") {
                return " " + markup + " ";
            }
            return (AFTER_LABEL.test(value.slice(Math.max(0, start - 3), start)) ? " " : "") + markup;
        });
    }

    function attribute(tagSource, name) {
        var match = new RegExp("\\s" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", "i").exec(tagSource);
        if (!match) {
            return "";
        }
        return match[1] !== undefined ? match[1] : match[2] !== undefined ? match[2] : match[3];
    }

    function isColour(value) {
        value = value.trim().toLowerCase().replace(/\s*!important/g, "");
        var channels;
        if (/^#[0-9a-f]{3,4}$/.test(value)) {
            channels = [1, 2, 3].map(function (at) { return parseInt(value.charAt(at) + value.charAt(at), 16); });
        } else if (/^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/.test(value)) {
            channels = [1, 3, 5].map(function (at) { return parseInt(value.slice(at, at + 2), 16); });
        } else if (value.indexOf("rgb") === 0) {
            channels = (value.match(/[0-9]+/g) || []).slice(0, 3).map(Number);
            if (channels.length < 3 ||
                    (/[,/]\s*0(?:\.0*)?%?\s*\)$/.test(value) && value.indexOf("rgba") === 0)) {
                return false;
            }
        } else {
            return /^[a-z]+$/.test(value) && !(value in PLAIN_COLOURS);
        }
        return Math.max.apply(null, channels) - Math.min.apply(null, channels) > COLOUR_SPREAD;
    }

    function standsOut(name, tagSource) {
        if (name in BOLD_TAGS) {
            return true;
        }
        if (name === "font" && isColour(attribute(tagSource, "color"))) {
            return true;
        }
        return attribute(tagSource, "style").split(";").some(function (rule) {
            var colon = rule.indexOf(":");
            var key = (colon < 0 ? rule : rule.slice(0, colon)).trim().toLowerCase();
            var value = colon < 0 ? "" : rule.slice(colon + 1).trim().toLowerCase();
            return (key === "font-weight" && /^(?:bold|[6-9]00)/.test(value)) ||
                ((key === "text-decoration" || key === "text-decoration-line") && value.indexOf("underline") >= 0) ||
                ((key === "color" || key === "background" || key === "background-color") && isColour(value));
        });
    }

    // Every side of a card is read twice, for its text and for its marks. On a
    // Kindle that is a third of the work, so the last few are remembered.
    var recent = new Map();

    function extractText(value) {
        var known = recent.get(value);
        if (!known) {
            known = readText(formulasToHtml(value));
            if (recent.size >= 8) {
                recent.clear();
            }
            recent.set(value, known);
        }
        return known;
    }

    // {parts, looks}: the text in pieces, and for each piece whether it stands
    // out and its raised/lowered run as [kind, number] or null.
    function readText(value) {
        var parts = [];
        var looks = [];
        var styles = [];
        // Open <sup>/<sub> as [kind, first part inside].
        var scripts = [];
        var scriptCount = 0;
        var index = 0;
        function add(text) {
            parts.push(text);
            looks.push([styles.some(function (style) { return style[1]; }), null]);
        }
        function closeScript(kind) {
            if (!scripts.length || scripts[scripts.length - 1][0] !== kind) {
                return;
            }
            var start = scripts.pop()[1];
            var content = parts.slice(start).join("").trim();
            var converted = scriptText(kind, content);
            if (converted[0] === content && converted[1] === null) {
                return;
            }
            var bold = looks.slice(start).some(function (look) { return look[0]; });
            parts.length = start;
            looks.length = start;
            scriptCount += 1;
            parts.push(converted[0]);
            looks.push([bold, converted[1] ? [converted[1], scriptCount] : null]);
        }
        function closeStyle(tag) {
            for (var i = styles.length - 1; i >= 0; i--) {
                if (styles[i][0] === tag) {
                    styles.length = i;
                    return;
                }
            }
        }
        // Open lists as [ordered, items so far], and cells in the current row.
        var lists = [];
        var cells = 0;
        // A table row stays on one line with " | " between cells; list items
        // get "• " or their number. Port of _TextExtractor._open/handle_endtag.
        function open(tag) {
            if (tag === "td" || tag === "th") {
                // The row (or the table) already started a line.
                add(cells ? " | " : "");
                cells += 1;
            } else if (tag === "tr") {
                cells = 0;
                add("\n");
            } else if (tag === "ul" || tag === "ol") {
                lists.push([tag === "ol", 0]);
                add("\n");
            } else if (tag === "li") {
                var marker = "• ";
                if (lists.length) {
                    lists[lists.length - 1][1] += 1;
                    if (lists[lists.length - 1][0]) {
                        marker = lists[lists.length - 1][1] + ". ";
                    }
                }
                add("\n" + marker);
            } else if (tag === "br" || BLOCK_TAGS[tag]) {
                add("\n");
            }
        }
        function close(tag) {
            if (tag === "sup" || tag === "sub") {
                closeScript(tag);
                return;
            }
            closeStyle(tag);
            if (tag === "td" || tag === "th" || tag === "tr" || tag === "li") {
                return;
            }
            if ((tag === "ul" || tag === "ol") && lists.length) {
                lists.pop();
            }
            if (BLOCK_TAGS[tag]) {
                add("\n");
            }
        }
        while (index < value.length) {
            var next = value.indexOf("<", index);
            if (next < 0) {
                add(decodeEntities(value.slice(index)));
                break;
            }
            if (next > index) {
                add(decodeEntities(value.slice(index, next)));
            }
            if (value.startsWith("<!--", next)) {
                var commentEnd = value.indexOf("-->", next + 4);
                index = commentEnd < 0 ? value.length : commentEnd + 3;
                continue;
            }
            if (value.startsWith("<!", next) || value.startsWith("<?", next)) {
                var declEnd = value.indexOf(">", next);
                index = declEnd < 0 ? value.length : declEnd + 1;
                continue;
            }
            var name = TAG_NAME.exec(value.slice(next, next + 40));
            if (!name) {
                add("<");
                index = next + 1;
                continue;
            }
            var tag = name[1].toLowerCase();
            var end = tagEnd(value, next);
            if (value.charAt(next + 1) === "/") {
                close(tag);
            } else {
                if (tag === "p" && !end[1]) {
                    closeStyle("p");
                }
                open(tag);
                if (!end[1]) {
                    if (tag === "sup" || tag === "sub") {
                        scripts.push([tag, parts.length]);
                    } else if (tag in STYLE_TAGS) {
                        styles.push([tag, standsOut(tag, value.slice(next, end[0]))]);
                    }
                }
            }
            index = end[0];
        }
        return { parts: parts, looks: looks };
    }

    var MAY_HAVE_MARKS = /<\s*(?:b|strong|u|ins|mark|font|sup|sub)\b|<[^>]*\sstyle\s*=/i;
    var MAX_MARKS = 200;

    // Where `text` stands out: [start, length, kind] in characters (code
    // points), kind "b", "sup" or "sub". Port of text_marks: the text and its
    // HTML sources differ in spaces only, or one is a part of the other.
    function textMarks(text, sources) {
        if (!sources.some(function (source) { return MAY_HAVE_MARKS.test(source) || hasFormula(source); })) {
            return [];
        }
        var solid = [];
        var target = [];
        Array.from(text).forEach(function (char, at) {
            if (!/\s/.test(char)) {
                solid.push(at);
                target.push(char);
            }
        });
        // Array positions, not UTF-16 ones: a rare character counts as one.
        function find(where, what, from) {
            for (var at = from; at + what.length <= where.length; at++) {
                var same = 0;
                while (same < what.length && where[at + same] === what[same]) {
                    same += 1;
                }
                if (same === what.length) {
                    return at;
                }
            }
            return -1;
        }
        var looks = solid.map(function () { return [false, null]; });
        var cursor = 0;
        sources.forEach(function (source, number) {
            var extracted = extractText(source);
            var chars = [];
            var found = [];
            extracted.parts.forEach(function (part, at) {
                var look = extracted.looks[at];
                Array.from(part).forEach(function (char) {
                    if (!/\s/.test(char)) {
                        chars.push(char);
                        found.push([look[0], look[1] && [look[1][0], number + "/" + look[1][1]]]);
                    }
                });
            });
            if (!chars.length || !target.length) {
                return;
            }
            var at = find(target, chars, cursor);
            if (at >= 0) {
                found.forEach(function (look, offset) { looks[at + offset] = look; });
                cursor = at + found.length;
            } else if (sources.length === 1) {
                at = find(chars, target, 0);
                if (at >= 0) {
                    looks = found.slice(at, at + solid.length);
                }
            }
        });
        // All of it in bold says nothing.
        if (looks.every(function (look) { return look[0]; })) {
            looks = looks.map(function (look) { return [false, look[1]]; });
        }

        var marks = [];
        function collect(kindOf) {
            var run = null;
            looks.forEach(function (look, at) {
                var key = kindOf(look);
                if (key && run && run.id === key[1]) {
                    run.last = solid[at];
                    return;
                }
                if (run) {
                    marks.push([run.first, run.last - run.first + 1, run.kind]);
                }
                run = key && { id: key[1], kind: key[0], first: solid[at], last: solid[at] };
            });
            if (run) {
                marks.push([run.first, run.last - run.first + 1, run.kind]);
            }
        }
        collect(function (look) { return look[0] ? ["b", "b"] : null; });
        collect(function (look) { return look[1]; });
        marks.sort(function (a, b) { return a[0] - b[0] || (a[2] < b[2] ? -1 : a[2] > b[2] ? 1 : 0); });
        return marks.slice(0, MAX_MARKS);
    }

    function htmlToText(value) {
        var text = extractText(value).parts.join("")
            .replace(/\r\n/g, "\n").replace(/\r/g, "\n");
        var lines = text.split("\n").map(function (line) {
            return line.split(/\s+/).filter(Boolean).join(" ");
        });
        var compact = [];
        for (var i = 0; i < lines.length; i++) {
            if (lines[i] || (compact.length && compact[compact.length - 1])) {
                compact.push(lines[i]);
            }
        }
        return compact.join("\n").trim();
    }

    var UNSUPPORTED_MARKUP = /<\s*(?:script|style|math|canvas)\b|\{\{\s*cloze\s*:|\{\{\s*c\d+\s*::/i;
    var MEDIA_MARKUP = /<\s*(?:img|audio|video|iframe|object|embed|svg)\b[^>]*>/gi;
    var MEDIA_SHORTCODE = /\[(?:sound|ankiimage):[^\]]*\]?/gi;
    // Non-global copies for .test(), whose g-flag siblings carry lastIndex.
    var MEDIA_MARKUP_TEST = /<\s*(?:img|audio|video|iframe|object|embed|svg)\b[^>]*>/i;
    var MEDIA_SHORTCODE_TEST = /\[(?:sound|ankiimage):[^\]]*\]?/i;
    var IMAGE_SRC = /<\s*img\b[^>]*\bsrc\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))/gi;
    var IMAGE_SHORTCODE = /\[ankiimage:([^\]]+)\]/gi;
    var IMAGE_SRC_TEST = /<\s*img\b[^>]*\bsrc\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))/i;
    var IMAGE_SHORTCODE_TEST = /\[ankiimage:([^\]]+)\]/i;
    var EMBEDDED_OPTION = /^\s*([A-Z])\s*[\.．、:：]\s*(.+?)\s*$/gm;
    // Answer labels at the start of the back ("A", "A、C", "B. ..."), but not
    // an English sentence that starts with "A" ("A good plan"), nor "A = πr²".
    var ANSWER_LABELS = /^\s*([A-Z](?:\s*[,，、/]\s*[A-Z])*)(?!\s*[=<>≤≥≠≈≡+×÷∈∝])(?![^\S\n]+[a-z]{2,}(?:[\s,.;:!?'’-]|$))\s*[\.．、:：]?\s*(?:\s|$)/;
    // One cloze deletion with no nested "{{" or "}}" inside, so repeated
    // passes resolve nested clozes from the innermost out.
    var CLOZE = /\{\{c(\d+)::((?:(?!\{\{|\}\})[\s\S])*?)(?:::((?:(?!\{\{|\}\})[\s\S])*?))?\}\}/g;
    var IMAGE_OCCLUSION = "image-occlusion:";
    // Field names that usually hold the answer, for note types nothing else
    // recognised. Checked in this order.
    var BACK_HINTS = [
        "back", "answer", "背面", "后面", "答案", "response", "解析", "解释", "释义",
        "meaning", "definition", "translation", "翻译", "意思", "explanation",
    ];

    function cardText(value) {
        if (UNSUPPORTED_MARKUP.test(value)) {
            return [null, "unsupported_markup"];
        }
        return [htmlToText(value), null];
    }

    function withoutMedia(value) {
        return String(value == null ? "" : value).replace(MEDIA_MARKUP, " ").replace(MEDIA_SHORTCODE, " ");
    }

    function clean(value) {
        var result = cardText(withoutMedia(value));
        return result[1] ? null : result[0];
    }

    function charCount(value) {
        return Array.from(value).length;
    }

    // Note on the card where its text is bold, raised or lowered. Port of
    // _add_marks: `optionsFrom` is the options' own HTML, or the front's text
    // they were part of; only raised and lowered parts of an option count,
    // because bold could give the answer away.
    function addMarks(card, frontSources, backSources, optionsFrom) {
        [["front", frontSources], ["back", backSources]].forEach(function (side) {
            var marks = textMarks(card[side[0]], side[1].map(withoutMedia));
            if (marks.length) {
                card[side[0] + "_marks"] = marks;
            }
        });
        if (!optionsFrom || !optionsFrom.length || !card.options) {
            return;
        }
        var found;
        if (typeof optionsFrom === "string") {
            var whole = textMarks(optionsFrom, frontSources.map(withoutMedia));
            var cursor = card.front.length;
            found = card.options.map(function (option, index) {
                cursor = optionsFrom.indexOf(optionLabel(index), cursor) + 1;
                var at = optionsFrom.indexOf(option, cursor);
                cursor = Math.max(cursor, at + option.length);
                if (at < 0) {
                    return [];
                }
                var first = charCount(optionsFrom.slice(0, at));
                var end = first + charCount(option);
                return whole.filter(function (mark) {
                    return mark[0] >= first && mark[0] + mark[1] <= end;
                }).map(function (mark) { return [mark[0] - first, mark[1], mark[2]]; });
            });
        } else {
            found = card.options.map(function (option, index) {
                return textMarks(option, [withoutMedia(optionsFrom[index])]);
            });
        }
        found = found.map(function (marks) {
            return marks.filter(function (mark) { return mark[2] !== "b"; });
        });
        if (!found.some(function (marks) { return marks.length; })) {
            return;
        }
        card.options_marks = found;
        // The back repeats the right options.
        var backMarks = card.back_marks || [];
        card.correct_indices.forEach(function (index) {
            var label = optionLabel(index) + ". ";
            var at = card.back.indexOf(label + card.options[index]);
            if (at < 0) {
                return;
            }
            var first = charCount(card.back.slice(0, at)) + label.length;
            found[index].forEach(function (mark) {
                var known = backMarks.some(function (other) {
                    return other[0] === first + mark[0] && other[1] === mark[1] && other[2] === mark[2];
                });
                if (!known) {
                    backMarks.push([first + mark[0], mark[1], mark[2]]);
                }
            });
        });
        if (backMarks.length) {
            backMarks.sort(function (a, b) { return a[0] - b[0] || (a[2] < b[2] ? -1 : a[2] > b[2] ? 1 : 0); });
            card.back_marks = backMarks.slice(0, MAX_MARKS);
        }
    }

    function hasMedia(value) {
        return MEDIA_MARKUP_TEST.test(value) || MEDIA_SHORTCODE_TEST.test(value);
    }

    // ------------------------------------------------------------------
    // Name helpers
    // ------------------------------------------------------------------

    function nameKey(value) {
        return String(value).toLowerCase().replace(/[\s_-]+/g, "");
    }

    function optionOrder(value) {
        var normalized = nameKey(value);
        var numeric = /^(?:option|choice|select|选项)(\d+)$/.exec(normalized);
        if (numeric) {
            return parseInt(numeric[1], 10);
        }
        var letter = /^(?:option|choice|select|选项)([a-z])$/.exec(normalized);
        if (letter) {
            return letter[1].toUpperCase().charCodeAt(0) - 64;
        }
        if (/^[a-z]$/.test(normalized)) {
            return normalized.toUpperCase().charCodeAt(0) - 64;
        }
        return null;
    }

    function findIndex(indexes, names) {
        for (var i = 0; i < names.length; i++) {
            var key = nameKey(names[i]);
            if (key in indexes) {
                return indexes[key];
            }
        }
        return null;
    }

    function parseMappingIndexes(value, fieldCount, label) {
        if (value == null) {
            return [];
        }
        if (!Array.isArray(value)) {
            throw AnkiError(label + " must be a list of field indexes");
        }
        var indexes = [];
        for (var i = 0; i < value.length; i++) {
            var index = typeof value[i] === "number" ? Math.trunc(value[i])
                : /^-?\d+$/.test(String(value[i]).trim()) ? parseInt(value[i], 10)
                : NaN;
            if (!isFinite(index)) {
                throw AnkiError(label + " contains a non-integer field index");
            }
            if (index < 0 || index >= fieldCount) {
                throw AnkiError(label + " field index " + index + " is out of range");
            }
            indexes.push(index);
        }
        return indexes;
    }

    function extractField(fields, index) {
        return index >= 0 && index < fields.length ? fields[index] : "";
    }

    function field(fields, index) {
        return extractField(fields, index == null ? -1 : index);
    }

    function joinedText(fields, indexes) {
        var parts = [];
        for (var i = 0; i < indexes.length; i++) {
            var part = clean(field(fields, indexes[i]));
            if (part) {
                parts.push(part);
            }
        }
        return parts.join("\n");
    }

    function fieldsAt(fields, indexes) {
        return indexes.map(function (index) { return field(fields, index); });
    }

    // Back field for an unrecognised note type: a field named like an
    // answer, else the first later field with text or an image in the first
    // note.
    function suggestBack(names, sample) {
        if (names.length < 2) {
            return [];
        }
        var keyed = Object.create(null);
        for (var i = 1; i < names.length; i++) {
            keyed[nameKey(names[i])] = i;
        }
        for (var h = 0; h < BACK_HINTS.length; h++) {
            var key = nameKey(BACK_HINTS[h]);
            if (key in keyed) {
                return [keyed[key]];
            }
        }
        for (var index = 1; index < names.length; index++) {
            var value = extractField(sample, index);
            if (clean(value) || IMAGE_SRC_TEST.test(value) || IMAGE_SHORTCODE_TEST.test(value)) {
                return [index];
            }
        }
        return [names.length - 1];
    }

    // Per template ord: the fields its question side shows, and the field its
    // {{type:Field}} box checks. Port of _template_refs.
    function templateRefs(model, indexes) {
        var result = {};
        var templates = Array.isArray(model.tmpls) ? model.tmpls : [];
        templates.forEach(function (template, position) {
            if (template === null || typeof template !== "object" || Array.isArray(template)) {
                return;
            }
            var templateOrd = Number.isInteger(template.ord) ? template.ord : position;
            var shown = [];
            var typed = null;
            var pattern = /\{\{([^{}]+)\}\}/g;
            var qfmt = String(template.qfmt || "");
            var match;
            while ((match = pattern.exec(qfmt)) !== null) {
                var ref = match[1].trim();
                if (!ref || "#^/!".indexOf(ref.charAt(0)) >= 0) {
                    continue;
                }
                var parts = ref.split(":").map(function (part) { return part.trim(); });
                var key = nameKey(parts[parts.length - 1]);
                if (!(key in indexes)) {
                    continue;
                }
                if (shown.indexOf(indexes[key]) < 0) {
                    shown.push(indexes[key]);
                }
                var lowered = parts.map(function (part) { return part.toLowerCase(); });
                if (lowered[0] === "type" && lowered.indexOf("cloze") < 0) {
                    typed = indexes[key];
                }
            }
            result[templateOrd] = { shown: shown, typed: typed };
        });
        return result;
    }

    function isClozeModel(model) {
        return typeof model.type === "number" && model.type === 1;
    }

    // Fields the cloze template reads ({{cloze:Text}}), in field order.
    function clozeFieldIndexes(model, indexes) {
        var found = {};
        var templates = Array.isArray(model.tmpls) ? model.tmpls : [];
        templates.forEach(function (template) {
            if (template === null || typeof template !== "object" || Array.isArray(template)) {
                return;
            }
            var pattern = /\{\{cloze:([^}]+)\}\}/gi;
            var qfmt = String(template.qfmt || "");
            var match;
            while ((match = pattern.exec(qfmt)) !== null) {
                var key = nameKey(match[1].split(":").pop());
                if (key in indexes) {
                    found[indexes[key]] = true;
                }
            }
        });
        var result = Object.keys(found).map(Number).sort(function (a, b) { return a - b; });
        if (result.length) {
            return result;
        }
        var textIndex = findIndex(indexes, ["text", "文字", "正文"]);
        if (textIndex !== null) {
            return [textIndex];
        }
        return Object.keys(indexes).length ? [0] : [];
    }

    // Render cloze `number` hidden (front) or revealed (back). Other cloze
    // numbers show their text. Returns [html, raw answers of the active cloze].
    function renderCloze(value, number, reveal) {
        var answers = [];
        function replace(whole, clozeNumber, answer, hint) {
            if (parseInt(clozeNumber, 10) !== number) {
                return answer;
            }
            answers.push(answer);
            // Bold, as Anki shows it.
            return "<b>[" + (reveal ? answer : hint || "...") + "]</b>";
        }
        var previous = null;
        while (previous !== value) {
            previous = value;
            value = value.replace(CLOZE, replace);
        }
        return [value, answers];
    }

    // What the cloze hides, as text; part of a formula is read as a formula.
    // Port of _expected_answers.
    function expectedAnswers(value, number) {
        var previous = null;
        while (previous !== value) {
            previous = value;
            value = value.replace(CLOZE, function (whole, clozeNumber, answer) {
                return parseInt(clozeNumber, 10) === number ? "\ue000" + answer + "\ue001" : answer;
            });
        }
        var spans = formulaSpans(value);
        var found = [];
        var starts = [];
        for (var at = 0; at < value.length; at++) {
            if (value.charAt(at) === "\ue000") {
                starts.push(at + 1);
            } else if (value.charAt(at) === "\ue001" && starts.length) {
                var start = starts.pop();
                var answer = value.slice(start, at).replace(/[\ue000\ue001]/g, "");
                if (spans.some(function (span) { return span[0] < start && at + 1 <= span[1]; })) {
                    answer = "\\(" + answer + "\\)";
                }
                var text = clean(answer);
                if (text) {
                    found.push(text.trim());
                }
            }
        }
        return found;
    }

    // Raw/clean front and back for one cloze card, or a skip reason string.
    function clozeCard(fields, model, number) {
        var rawFrontParts = [];
        var rawBackParts = [];
        var answers = [];
        var expected = [];
        model.frontIndexes.forEach(function (index) {
            var hidden = renderCloze(field(fields, index), number, false);
            var revealed = renderCloze(field(fields, index), number, true);
            rawFrontParts.push(hidden[0]);
            rawBackParts.push(revealed[0]);
            answers = answers.concat(hidden[1]);
            expected = expected.concat(expectedAnswers(field(fields, index), number));
        });
        if (!answers.length) {
            return "cloze_not_found";
        }
        if (answers.some(function (answer) {
            return decodeEntities(answer).trim().indexOf(IMAGE_OCCLUSION) === 0;
        })) {
            return "image_occlusion";
        }
        var front = rawFrontParts.map(clean).filter(Boolean).join("\n");
        var backParts = rawBackParts.map(clean).filter(Boolean);
        var extra = joinedText(fields, model.backIndexes);
        if (extra) {
            backParts.push(extra);
        }
        return {
            frontSources: rawFrontParts,
            backSources: rawBackParts.concat(fieldsAt(fields, model.backIndexes)),
            front: front,
            back: backParts.join("\n"),
            expected: Array.from(new Set(expected)),
        };
    }

    function parseTags(rawTags) {
        return String(rawTags == null ? "" : rawTags).split(/\s+/).filter(Boolean);
    }

    function deckName(decks, deckId) {
        var raw = decks[String(deckId)];
        if (!raw) {
            return null;
        }
        var name = raw.name;
        return name ? String(name) : null;
    }

    // ------------------------------------------------------------------
    // Note-type detection (port of _models)
    // ------------------------------------------------------------------

    function detectModels(rawModels, fieldMapping) {
        if (!rawModels || rawModels.trim() === "" || rawModels.trim() === "{}") {
            throw AnkiError("collection has no note types");
        }
        var raw;
        try {
            raw = JSON.parse(rawModels);
        } catch (error) {
            throw AnkiError("collection models JSON is invalid: " + error.message);
        }
        if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
            throw AnkiError("collection models are not a note-type table");
        }

        var mapping = fieldMapping || {};
        var supported = {};
        var unsupported = [];
        var modelIds = Object.keys(raw);
        for (var m = 0; m < modelIds.length; m++) {
            var model = raw[modelIds[m]];
            if (model === null || typeof model !== "object" || Array.isArray(model)) {
                unsupported.push("Unnamed: malformed_note_type");
                continue;
            }
            var name = String(model.name == null ? "Unnamed" : model.name);
            var modelId;
            try {
                modelId = strictInt(model.id);
            } catch (idError) {
                unsupported.push(name + ": malformed_id");
                continue;
            }
            var fields = model.flds || [];
            if (!Array.isArray(fields)) {
                unsupported.push(name + ": malformed_fields");
                continue;
            }
            var indexes = Object.create(null);
            var names = [];
            for (var f = 0; f < fields.length; f++) {
                var entry = fields[f];
                if (entry === null || typeof entry !== "object" || Array.isArray(entry)) {
                    continue;
                }
                var fieldName = String(entry.name == null ? "" : entry.name);
                indexes[nameKey(fieldName)] = f;
                names.push(fieldName);
            }
            var optionPairs = [];
            for (var n = 0; n < names.length; n++) {
                var order = optionOrder(names[n]);
                if (order !== null) {
                    optionPairs.push([order, n]);
                }
            }
            optionPairs.sort(function (a, b) { return a[0] - b[0]; });
            var optionIndexes = optionPairs.map(function (pair) { return pair[1]; });
            var questionIndex = findIndex(indexes, ["question", "front", "prompt", "题目", "问题"]);
            var correctIndex = findIndex(indexes,
                ["correct", "correct answer", "answer", "答案", "正确选项", "正确答案"]);
            var explanationIndex = findIndex(indexes,
                ["explanation", "解析", "notes", "back", "说明", "answer explanation"]);
            var packedOptionsIndex = findIndex(indexes,
                ["options", "选项", "choices", "optionlist"]);
            var nameHint = name.toLowerCase();
            var forcedMultiple = ["multiple", "multi", "多选"].some(function (token) {
                return nameHint.indexOf(token) >= 0;
            });
            var detected = null;
            var reason = null;
            if (isClozeModel(model)) {
                var clozeIndexes = clozeFieldIndexes(model, indexes);
                var extraIndex = findIndex(indexes, ["back extra", "extra", "背面额外"]);
                detected = {
                    modelId: modelId, name: name, kind: "cloze",
                    optionIndexes: [], packedOptionsIndex: null,
                    correctIndex: null, explanationIndex: null,
                    forcedMultiple: false,
                    frontIndexes: clozeIndexes,
                    backIndexes: extraIndex !== null && clozeIndexes.indexOf(extraIndex) < 0
                        ? [extraIndex] : [],
                };
            } else if (optionIndexes.length > 64) {
                reason = name + ": too_many_options";
            } else if (optionIndexes.length >= 2 && questionIndex !== null && correctIndex !== null) {
                detected = {
                    modelId: modelId, name: name, kind: "choice",
                    questionIndex: questionIndex, optionIndexes: optionIndexes,
                    packedOptionsIndex: null, correctIndex: correctIndex,
                    explanationIndex: explanationIndex, forcedMultiple: forcedMultiple,
                    frontIndexes: [questionIndex],
                    backIndexes: explanationIndex !== null ? [explanationIndex] : [],
                };
            } else if (packedOptionsIndex !== null && questionIndex !== null && correctIndex !== null) {
                detected = {
                    modelId: modelId, name: name, kind: "choice",
                    questionIndex: questionIndex, optionIndexes: [],
                    packedOptionsIndex: packedOptionsIndex, correctIndex: correctIndex,
                    explanationIndex: explanationIndex, forcedMultiple: forcedMultiple,
                    frontIndexes: [questionIndex],
                    backIndexes: explanationIndex !== null ? [explanationIndex] : [],
                };
            } else {
                var frontIndex = findIndex(indexes,
                    ["front", "question", "prompt", "正面", "前面", "题目", "问题"]);
                var backIndex = findIndex(indexes,
                    ["back", "answer", "背面", "后面", "答案", "response", "解析"]);
                if (frontIndex !== null && backIndex !== null) {
                    detected = {
                        modelId: modelId, name: name, kind: "short_answer",
                        frontIndex: frontIndex, backIndex: backIndex,
                        optionIndexes: [], packedOptionsIndex: null,
                        correctIndex: null, explanationIndex: null,
                        forcedMultiple: false,
                        frontIndexes: [frontIndex], backIndexes: [backIndex],
                    };
                } else {
                    reason = name + ": no_supported_card_shape";
                }
            }

            var spec = mapping[String(modelId)];
            if (spec !== null && spec !== undefined && typeof spec === "object" && !Array.isArray(spec)) {
                var mappedFront = parseMappingIndexes(spec.front, names.length, name + " front");
                var mappedBack = parseMappingIndexes(spec.back, names.length, name + " back");
                if (mappedFront.length) {
                    if (detected && detected.kind === "cloze") {
                        detected = {
                            modelId: modelId, name: name, kind: "cloze",
                            optionIndexes: [], packedOptionsIndex: null,
                            correctIndex: null, explanationIndex: null,
                            forcedMultiple: false,
                            frontIndexes: mappedFront, backIndexes: mappedBack,
                        };
                    } else if (detected && detected.kind === "choice") {
                        detected = {
                            modelId: modelId, name: name, kind: "choice",
                            questionIndex: mappedFront[0],
                            optionIndexes: detected.optionIndexes,
                            packedOptionsIndex: detected.packedOptionsIndex,
                            correctIndex: detected.correctIndex,
                            explanationIndex: mappedBack.length ? mappedBack[0] : detected.explanationIndex,
                            forcedMultiple: detected.forcedMultiple,
                            frontIndexes: mappedFront, backIndexes: mappedBack,
                        };
                    } else {
                        detected = {
                            modelId: modelId, name: name, kind: "short_answer",
                            frontIndex: mappedFront[0],
                            backIndex: mappedBack.length ? mappedBack[0] : null,
                            optionIndexes: [], packedOptionsIndex: null,
                            correctIndex: null, explanationIndex: null,
                            forcedMultiple: false,
                            frontIndexes: mappedFront, backIndexes: mappedBack,
                        };
                    }
                }
            }
            if (detected && detected.kind === "short_answer") {
                var refs = templateRefs(model, indexes);
                var frontSet = detected.frontIndexes;
                var backSet = detected.backIndexes;
                detected.reverseOrds = Object.keys(refs).map(Number).filter(function (templateOrd) {
                    var shownFields = refs[templateOrd].shown;
                    return templateOrd !== 0
                        && shownFields.some(function (index) { return backSet.indexOf(index) >= 0; })
                        && !shownFields.some(function (index) { return frontSet.indexOf(index) >= 0; });
                }).sort(function (a, b) { return a - b; });
                detected.typeAnswerIndex = refs[0] ? refs[0].typed : null;
            }
            if (detected) {
                supported[modelId] = detected;
            } else if (reason) {
                unsupported.push(reason);
            }
        }
        return [supported, unsupported];
    }

    function strictInt(value) {
        if (typeof value === "boolean") {
            return value ? 1 : 0;
        }
        if (typeof value === "number" && isFinite(value)) {
            return Math.trunc(value);
        }
        if (typeof value === "string" && /^[-+]?\d+$/.test(value.trim())) {
            return parseInt(value, 10);
        }
        throw new TypeError("not an integer");
    }

    // ------------------------------------------------------------------
    // Media
    // ------------------------------------------------------------------

    function safeMediaName(value) {
        var name = String(value).split("/").pop().split("\\").pop();
        name = name.replace(/[^A-Za-z0-9._-]+/g, "_");
        return name || "image";
    }

    function splitName(name) {
        var dot = name.lastIndexOf(".");
        if (dot <= 0) {
            return { stem: name, suffix: "" };
        }
        return { stem: name.slice(0, dot), suffix: name.slice(dot) };
    }

    function sniffDimensions(data) {
        return K.imageDimensions(data) || { width: 600, height: 400 };
    }

    function ApkgArchive(fileBytes, fileName) {
        if (String(fileName || "").slice(-5).toLowerCase() !== ".apkg") {
            throw AnkiError("the Kindle importer accepts an .apkg file");
        }
        this.fileName = fileName;
        this._mediaCatalog = null;
        try {
            this.zip = new K.ZipReader(fileBytes);
        } catch (error) {
            throw AnkiError("cannot open " + fileName + ": " + error.message);
        }
    }

    // Anki's default export: everything zstd-compressed, the cards in
    // collection.anki21b, and collection.anki2 only a placeholder note asking
    // to update Anki. With "Support older Anki versions" none of this applies.
    ApkgArchive.prototype.isCompressedExport = function () {
        return this.zip.has("collection.anki21b") && !this.zip.has("collection.anki21");
    };

    // Read the collection, the media list or a media file, uncompressed.
    ApkgArchive.prototype.readFile = function (name) {
        var compressed = this.isCompressedExport();
        return this.zip.read(name).then(function (bytes) {
            if (!compressed) {
                return bytes;
            }
            try {
                return K.unzstd(bytes, K.MAX_ZIP_ENTRY_BYTES);
            } catch (error) {
                throw AnkiError("cannot decompress " + name + ": " + error.message);
            }
        });
    };

    ApkgArchive.prototype.collectionName = function () {
        if (this.isCompressedExport()) {
            return "collection.anki21b";
        }
        if (this.zip.has("collection.anki21")) {
            return "collection.anki21";
        }
        if (this.zip.has("collection.anki2")) {
            return "collection.anki2";
        }
        throw AnkiError(".apkg has no collection.anki21 or collection.anki2");
    };

    ApkgArchive.prototype.readCollection = function () {
        return this.readFile(this.collectionName()).then(function (bytes) {
            try {
                return new K.SQLite(bytes);
            } catch (error) {
                throw AnkiError("cannot read Anki collection tables: " + error.message);
            }
        });
    };

    // [number, value] of each field in a protobuf message: a number for a
    // varint, bytes for text and nested messages.
    function messageFields(data) {
        var offset = 0;
        var fields = [];
        function varint() {
            var value = 0;
            for (var scale = 1, count = 0; count < 10; scale *= 128, count++) {
                if (offset >= data.length) break;
                var byte = data[offset++];
                value += (byte & 0x7F) * scale;
                if (byte < 0x80) return value;
            }
            throw AnkiError("damaged message in the Anki export");
        }
        while (offset < data.length) {
            var tag = varint();
            var kind = tag % 8;
            var number = Math.floor(tag / 8);
            if (kind === 0) {
                fields.push([number, varint()]);
                continue;
            }
            var size = kind === 2 ? varint() : kind === 1 ? 8 : kind === 5 ? 4 : Infinity;
            if (offset + size > data.length) {
                throw AnkiError("damaged message in the Anki export");
            }
            fields.push([number, data.subarray(offset, offset + size)]);
            offset += size;
        }
        return fields;
    }

    function messageNumber(data, number, fallback) {
        return messageFields(data).reduce(function (found, field) {
            return field[0] === number && typeof field[1] === "number" ? field[1] : found;
        }, fallback);
    }

    function messageText(data, number) {
        return messageFields(data).reduce(function (found, field) {
            return field[0] === number && typeof field[1] !== "number"
                ? new TextDecoder("utf-8").decode(field[1]) : found;
        }, "");
    }

    ApkgArchive.prototype.mediaCatalog = function () {
        if (this._mediaCatalog) {
            return this._mediaCatalog;
        }
        var compressed = this.isCompressedExport();
        this._mediaCatalog = this.readFile("media").then(function (bytes) {
            if (compressed) {
                return messageFields(bytes).filter(function (field) {
                    return field[0] === 1 && typeof field[1] !== "number";
                }).map(function (field, index) {
                    return [String(messageNumber(field[1], 255, index)), messageText(field[1], 1)];
                });
            }
            var raw = JSON.parse(new TextDecoder("utf-8").decode(bytes));
            if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
                return [];
            }
            return Object.keys(raw).map(function (archiveName) {
                return [archiveName, String(raw[archiveName])];
            });
        }).catch(function () {
            return [];
        }).then(function (entries) {
            return entries.map(function (entry) {
                return [entry[0], decodeEntities(entry[1])];
            });
        });
        // Filter to entries that really exist in the archive, then allocate
        // unique output names against the full set up front so a deduplicated
        // name can never collide with a later real name.
        var self = this;
        return this._mediaCatalog.then(function (entries) {
            var present = [];
            var taken = {};
            entries.forEach(function (entry) {
                if (self.zip.has(entry[0])) {
                    present.push(entry);
                }
            });
            var finalNames = present.map(function (entry) {
                var base = safeMediaName(entry[1]);
                var candidate = base;
                var counter = 1;
                while (candidate in taken) {
                    counter += 1;
                    var parts = splitName(base);
                    candidate = parts.stem + "_" + counter + parts.suffix;
                }
                taken[candidate] = true;
                return candidate;
            });
            // Sizes stay unknown here: decompressing every file (audio too)
            // at once runs a phone's browser out of memory on large decks.
            // fillImageSizes reads only the images cards use, one at a time.
            var catalog = {};
            for (var i = 0; i < present.length; i++) {
                catalog[present[i][1]] = {
                    archiveName: present[i][0],
                    name: finalNames[i],
                    width: null,
                    height: null,
                };
            }
            return catalog;
        });
    };

    // Set width/height on every image reference in cards, reading each
    // referenced file once and in turn so only one is in memory at a time.
    function fillImageSizes(archive, catalog, cards) {
        var refsByName = {};
        cards.forEach(function (card) {
            ["front_images", "back_images"].forEach(function (field) {
                (card[field] || []).forEach(function (ref) {
                    (refsByName[ref.name] = refsByName[ref.name] || []).push(ref);
                });
            });
        });
        var archiveNames = {};
        Object.keys(catalog).forEach(function (sourceName) {
            archiveNames[catalog[sourceName].name] = catalog[sourceName].archiveName;
        });
        return Object.keys(refsByName).sort().reduce(function (previous, name) {
            return previous.then(function () {
                return archive.readFile(archiveNames[name]).then(sniffDimensions, function () {
                    return sniffDimensions(new Uint8Array(0));
                }).then(function (dimensions) {
                    refsByName[name].forEach(function (ref) {
                        ref.width = dimensions.width;
                        ref.height = dimensions.height;
                    });
                });
            });
        }, Promise.resolve());
    }

    function catalogAsset(catalog, sourceName) {
        var base = sourceName.split("/").pop().split("\\").pop();
        return catalog[sourceName] || catalog[base];
    }

    function imageSources(value) {
        var names = [];
        var match;
        IMAGE_SRC.lastIndex = 0;
        while ((match = IMAGE_SRC.exec(value)) !== null) {
            names.push(match[1] != null ? match[1] : match[2] != null ? match[2] : match[3]);
        }
        IMAGE_SHORTCODE.lastIndex = 0;
        while ((match = IMAGE_SHORTCODE.exec(value)) !== null) {
            names.push(match[1]);
        }
        return names;
    }

    function imageRefs(value, catalog) {
        var names = imageSources(value);
        var result = [];
        var seen = {};
        for (var i = 0; i < names.length; i++) {
            var sourceName = decodeEntities(names[i]).trim();
            var asset = catalogAsset(catalog, sourceName);
            if (!asset) {
                // Anki's editor stores names with spaces or CJK URL-encoded.
                try {
                    asset = catalogAsset(catalog, decodeURIComponent(sourceName));
                } catch (malformed) {
                    asset = null;
                }
            }
            if (!asset || asset.name in seen) {
                continue;
            }
            seen[asset.name] = true;
            result.push({ name: asset.name, width: asset.width, height: asset.height });
        }
        // A pack allows this many images per side; more would fail the whole pack.
        return result.slice(0, MAX_IMAGES_PER_CARD);
    }

    // ------------------------------------------------------------------
    // Choice answers
    // ------------------------------------------------------------------

    function optionLabel(index) {
        var label = "";
        index += 1;
        while (index > 0) {
            var remainder = (index - 1) % 26;
            label = String.fromCharCode(65 + remainder) + label;
            index = Math.floor((index - 1) / 26);
        }
        return label;
    }

    var A_FORMULA = "\ufffc";
    var SEPARATORS = /[,，;；\/、\s]+/;
    var LABELS = /^[A-Z](?:[,，、\/\s]*[A-Z])*$/;
    var POSITIONS = /^[0-9]+(?:[\s|,，;；\/、]+[0-9]+)*$/;

    // Which of `options` the answer field names. Null is an option field left
    // blank: it keeps its place, but nothing refers to it. `packed`: the
    // options come from one || field, where numbers are positions.
    // Port of _correct_indices.
    function correctIndices(raw, options, packed) {
        raw = String(raw == null ? "" : raw);
        var value = raw.replace(/<[^>]+>/g, " ").trim();
        function offered(index) {
            return index >= 0 && index < options.length && options[index] !== null;
        }
        if (packed && POSITIONS.test(value)) {
            // Before the texts: of 2||4||6||8, answer 2 is the second one, 4.
            var positions = sortedUnique(value.match(/[0-9]+/g).map(function (number) {
                return parseInt(number, 10) - 1;
            }));
            if (positions.every(offered)) {
                return positions;
            }
        }

        var texts = [];
        options.forEach(function (option, index) {
            if (option) {
                texts.push([option.replace(/\s+/g, ""), index]);
            }
        });
        function named(text) {
            text = text.replace(/\s+/g, "");
            var same = texts.filter(function (item) { return item[0] === text; })[0] ||
                texts.filter(function (item) { return item[0].toLowerCase() === text.toLowerCase(); })[0];
            return same ? same[1] : -1;
        }

        var formulas = [];
        var shown = clean(replaceFormulas(raw, function (start, end) {
            formulas.push(clean(raw.slice(start, end)) || "");
            return String.fromCharCode(0xE000 + Math.min(formulas.length, 6000) - 1);
        })) || "";
        var shownWords = shown.split(SEPARATORS);
        if (formulas.length) {
            shownWords = shownWords.map(function (word) {
                return word.replace(/[\ue000-\uf76f]/g, function (char) {
                    return formulas[char.charCodeAt(0) - 0xE000] || "";
                });
            });
            shown = clean(raw) || "";
        }
        var readings = [[shown, shownWords], [value, value.split(SEPARATORS)]];
        for (var r = 0; r < readings.length; r++) {
            var whole = readings[r][0] ? named(readings[r][0]) : -1;
            if (whole >= 0) {
                return [whole];
            }
            var matches = readings[r][1].filter(Boolean).map(named);
            if (matches.length && matches.indexOf(-1) < 0) {
                return sortedUnique(matches);
            }
        }

        // Labels and positions, but none from inside a formula, unless it is
        // nothing else.
        if (formulas.length) {
            value = LABELS.test(shown) ? shown
                : replaceFormulas(raw, function () { return A_FORMULA; }).replace(/<[^>]+>/g, " ").trim();
        }
        var upper = value.toUpperCase();
        // Run-together labels ("ACD") only when short and every letter is an
        // option, so a word such as "MITOCHONDRIA" is not read as labels.
        var condensed = upper.replace(/ /g, "");
        var runTogether = /^[A-Z]+$/.test(condensed) && condensed.length <= options.length &&
            condensed.split("").every(function (letter) {
                return offered(letter.charCodeAt(0) - 65);
            });
        var found = [];
        for (var i = 0; i < options.length; i++) {
            var letter = String.fromCharCode(65 + i);
            var bounded = new RegExp("(?:^|[^A-Z])" + letter + "(?:$|[^A-Z])").test(upper);
            if (offered(i) && (bounded || (runTogether && condensed.indexOf(letter) >= 0))) {
                found.push(i);
            }
        }
        if (found.length) {
            return sortedUnique(found);
        }

        var numbers = value.match(/\d+/g);
        if (numbers && numbers.length &&
            numbers.every(function (number) {
                return offered(parseInt(number, 10) - 1);
            })) {
            return sortedUnique(numbers.map(function (number) { return parseInt(number, 10) - 1; }));
        }
        return [];
    }

    function sortedUnique(values) {
        return Array.from(new Set(values)).sort(function (a, b) { return a - b; });
    }

    // The options with their places: an empty one counts as well.
    function packedOptionParts(raw) {
        var text = String(raw == null ? "" : raw).replace(/<br\s*\/?>/gi, "\n");
        var parts = [""];
        var cursor = 0;
        // A norm in a formula, \\(||x||\\), separates nothing.
        formulaSpans(text).concat([[text.length, text.length]]).forEach(function (span) {
            var plain = text.slice(cursor, span[0]).split("||");
            parts[parts.length - 1] += plain[0];
            parts = parts.concat(plain.slice(1));
            parts[parts.length - 1] += text.slice(span[0], span[1]);
            cursor = span[1];
        });
        return parts.map(function (part) { return part.trim(); });
    }

    function packedOptions(raw) {
        var parts = packedOptionParts(raw);
        var options = [];
        for (var i = 0; i < parts.length; i++) {
            var item = clean(parts[i]);
            if (item) {
                options.push(item);
            }
        }
        return options;
    }

    var MISSING_IMAGE = "（图片缺失）";

    // The text of each option: null for a blank field, "" when there is
    // nothing a Kindle can show. An option's images join the question's
    // images and the option says which ones ("（见图）（图2）").
    // Port of _options_with_images.
    function optionsWithImages(rawOptions, frontImages, catalog) {
        return rawOptions.map(function (raw) {
            var text = clean(raw) || "";
            var numbers = [];
            imageRefs(raw, catalog).forEach(function (image) {
                var names = frontImages.map(function (item) { return item.name; });
                if (names.indexOf(image.name) < 0) {
                    if (frontImages.length >= MAX_IMAGES_PER_CARD) {
                        return;
                    }
                    frontImages.push(image);
                    names.push(image.name);
                }
                numbers.push(String(names.indexOf(image.name) + 1));
            });
            if (numbers.length) {
                text = (text ? text + " " : "") + "（图" + numbers.join("、") + "）";
            } else if (!text && imageSources(raw).length) {
                text = MISSING_IMAGE;
            }
            return text || (hasMedia(raw) ? "" : null);
        });
    }

    var OPTION_LINE_START = /^\s*([A-Z])\s*[\.．、:：]/;

    // Put options written on one line ("A. 30% B. 20% C. 40%") on lines of
    // their own. Only the next letter in order splits a line, and only after
    // a space and not before a letter, so "采用 B.O.T 模式" stays whole.
    // Port of _split_inline_options.
    function splitInlineOptions(text) {
        var lines = [];
        var expected = null;
        text.split("\n").forEach(function (line) {
            var start = OPTION_LINE_START.exec(line);
            if (!start || (start[1] !== "A" && start[1] !== expected)) {
                lines.push(line);
                expected = null;
                return;
            }
            var label = start[1];
            while (label < "Z") {
                var following = String.fromCharCode(label.charCodeAt(0) + 1);
                var split = new RegExp("\\s" + following + "\\s*[\\.．、:：](?![A-Za-z.])")
                    .exec(line.slice(start[0].length));
                if (!split) {
                    break;
                }
                var cut = start[0].length + split.index;
                lines.push(line.slice(0, cut));
                line = line.slice(cut).replace(/^\s+/, "");
                start = OPTION_LINE_START.exec(line);
                label = following;
            }
            lines.push(line);
            expected = String.fromCharCode(label.charCodeAt(0) + 1);
        });
        return lines.join("\n");
    }

    // The sources are the HTML of both sides: a letter inside a formula names
    // no option. Port of _embedded_choice.
    function embeddedChoice(front, back, frontSources, backSources) {
        var found = letteredChoice(front, back);
        if (!found || !frontSources.concat(backSources).some(hasFormula)) {
            return found;
        }
        function without(sources) {
            return sources.map(function (source) {
                return clean(replaceFormulas(source, function () { return A_FORMULA; }));
            }).filter(Boolean).join("\n");
        }
        var plain = letteredChoice(without(frontSources), without(backSources));
        return plain && plain[1].length === found[1].length && String(plain[2]) === String(found[2]) ? found : null;
    }

    function letteredChoice(front, back) {
        front = splitInlineOptions(front);
        var matches = [];
        var match;
        EMBEDDED_OPTION.lastIndex = 0;
        while ((match = EMBEDDED_OPTION.exec(front)) !== null) {
            matches.push(match);
        }
        if (matches.length < 2 || matches[0][1] !== "A") {
            return null;
        }
        var labels = matches.map(function (item) { return item[1]; });
        for (var i = 0; i < labels.length; i++) {
            if (labels[i] !== String.fromCharCode(65 + i)) {
                return null;
            }
        }
        var question = front.slice(0, matches[0].index).trim();
        var options = matches.map(function (item) { return item[2].trim(); });
        if (!question || options.some(function (option) { return !option; })) {
            return null;
        }
        var answerMatch = ANSWER_LABELS.exec(back);
        if (!answerMatch) {
            return null;
        }
        var answerLabels = (answerMatch[1].toUpperCase().match(/[A-Z]/g)) || [];
        var correct = answerLabels.map(function (label) { return label.charCodeAt(0) - 65; });
        if (!correct.length || correct.some(function (index) { return index >= options.length; })) {
            return null;
        }
        return [question, options, sortedUnique(correct)];
    }

    // ------------------------------------------------------------------
    // Collection reading
    // ------------------------------------------------------------------

    function collectRows(database) {
        var cards = database.table("cards");
        if (!cards) {
            throw AnkiError("cannot read Anki collection tables: missing cards table");
        }
        var notes = database.table("notes");
        var noteById = {};
        if (notes) {
            notes.rows.forEach(function (note) {
                noteById[note.id] = note;
            });
        }
        var hasOdid = cards.columns.indexOf("odid") >= 0;
        var rows = cards.rows.map(function (card) {
            var note = card.nid != null ? noteById[card.nid] : null;
            return {
                cardId: card.id,
                noteId: note ? note.id : null,
                deckId: card.did,
                originalDeckId: hasOdid ? card.odid : null,
                cardOrd: card.ord,
                modelId: note ? note.mid : null,
                tags: note ? note.tags : null,
                fields: note ? note.flds : null,
            };
        });
        rows.sort(function (a, b) {
            return (a.deckId == null ? -1 : a.deckId) - (b.deckId == null ? -1 : b.deckId)
                || a.cardId - b.cardId;
        });
        return rows;
    }

    // ------------------------------------------------------------------
    // inspect / import
    // ------------------------------------------------------------------

    // The note types and decks as the JSON that older collections keep in
    // col. Newer collections have tables for them; only what the converter
    // uses is translated.
    function readNewTables(database) {
        var models = {};
        function byOrd(name) {
            var table = database.table(name);
            return table ? table.rows.sort(function (a, b) { return a.ord - b.ord; }) : [];
        }
        database.table("notetypes").rows.forEach(function (row) {
            models[row.id] = {
                id: row.id, name: row.name, type: messageNumber(row.config, 1, 0), flds: [], tmpls: [],
            };
        });
        byOrd("fields").forEach(function (row) {
            if (models[row.ntid]) models[row.ntid].flds.push({ name: row.name });
        });
        byOrd("templates").forEach(function (row) {
            if (models[row.ntid]) {
                models[row.ntid].tmpls.push({ ord: row.ord, qfmt: messageText(row.config, 1) });
            }
        });
        var decks = {};
        var deckTable = database.table("decks");
        (deckTable ? deckTable.rows : []).forEach(function (row) {
            decks[row.id] = { id: row.id, name: String(row.name).replace(/\x1f/g, "::") };
        });
        return { modelsText: JSON.stringify(models), decks: decks, decksError: false };
    }

    function readCollectionJson(database) {
        if (database.master().notetypes) {
            return readNewTables(database);
        }
        var col = database.table("col");
        if (!col) {
            throw AnkiError("collection database is missing the col table: missing col table");
        }
        var row = col.rows[0];
        if (!row) {
            throw AnkiError("collection database has no col row");
        }
        var models;
        try {
            models = JSON.parse(row.models);
        } catch (error) {
            models = undefined;
        }
        var decks;
        try {
            decks = JSON.parse(row.decks);
        } catch (error) {
            decks = undefined;
        }
        return { modelsText: row.models, decks: decks, decksError: decks === undefined };
    }

    function ApkgInspector(archive) {
        this.archive = archive;
    }

    ApkgInspector.prototype.read = function () {
        var self = this;
        return this.archive.readCollection().then(function (database) {
            var collection = readCollectionJson(database);
            var detected = detectModels(collection.modelsText, null);
            var supported = detected[0];
            var unsupported = detected[1];
            // inspect is deliberately lenient about a broken decks table;
            // importApkg is the one that refuses to continue on it.
            var decks = collection.decksError || collection.decks === null ||
                typeof collection.decks !== "object" || Array.isArray(collection.decks)
                ? {}
                : collection.decks;
            var samples = {};
            var notes = database.table("notes");
            if (notes) {
                notes.rows.forEach(function (note) {
                    if (note.mid == null) {
                        return;
                    }
                    if (!(note.mid in samples)) {
                        samples[note.mid] = String(note.flds == null ? "" : note.flds).split("\x1f");
                    }
                });
            }
            var cardDecks = {};
            var cards = database.table("cards");
            if (cards) {
                cards.rows.forEach(function (card) {
                    if (card.did != null) {
                        cardDecks[String(card.did)] = (cardDecks[String(card.did)] || 0) + 1;
                    }
                });
            }
            var models = [];
            var rawModels = collection.modelsText ? JSON.parse(collection.modelsText) : null;
            if (rawModels && typeof rawModels === "object" && !Array.isArray(rawModels)) {
                Object.keys(rawModels).forEach(function (key) {
                    var model = rawModels[key];
                    if (!model || typeof model !== "object" || Array.isArray(model)) {
                        return;
                    }
                    var modelId;
                    try {
                        modelId = strictInt(model.id);
                    } catch (error) {
                        return;
                    }
                    var fields = model.flds || [];
                    var names = [];
                    fields.forEach(function (entry) {
                        if (entry && typeof entry === "object" && !Array.isArray(entry)) {
                            names.push(String(entry.name == null ? "" : entry.name));
                        }
                    });
                    var detectedModel = supported[modelId];
                    var suggestedFront = detectedModel ? detectedModel.frontIndexes.slice()
                        : (names.length ? [0] : []);
                    var suggestedBack = detectedModel ? detectedModel.backIndexes.slice()
                        : suggestBack(names, samples[modelId] || []);
                    models.push({
                        id: modelId,
                        name: String(model.name == null ? "Unnamed" : model.name),
                        fields: names,
                        kind: detectedModel ? detectedModel.kind : "unknown",
                        suggested_front: suggestedFront,
                        suggested_back: suggestedBack,
                        sample: samples[modelId] || [],
                    });
                });
            }
            var deckNames = {};
            if (decks && typeof decks === "object" && !Array.isArray(decks)) {
                Object.keys(decks).forEach(function (deckId) {
                    var rawDeck = decks[deckId];
                    if (rawDeck && typeof rawDeck === "object" && !Array.isArray(rawDeck)) {
                        deckNames[deckId] = String(rawDeck.name || ("Deck " + deckId));
                    }
                });
            }
            var ranked = Object.keys(deckNames).sort(function (a, b) {
                return (cardDecks[b] || 0) - (cardDecks[a] || 0) || compareText(deckNames[a], deckNames[b]);
            });
            var titleDecks = Object.keys(deckNames).filter(function (deckId) {
                return (cardDecks[deckId] || 0) > 0;
            }).map(function (deckId) {
                return [deckNames[deckId], cardDecks[deckId], Number(deckId)];
            });
            var stem = self.archive.fileName.replace(/\.[^.]*$/, "");
            return {
                title: stem,
                file_name: self.archive.fileName,
                deck_names: ranked.map(function (deckId) { return deckNames[deckId]; }),
                suggested_title: titleForDecks(titleDecks),
                models: models,
                unsupported_models: unsupported.slice().sort(compareText),
            };
        });
    };

    // Compare by code point, as Python does, so both converters order names
    // with emoji or other astral characters the same way.
    function compareText(a, b) {
        var x = Array.from(a);
        var y = Array.from(b);
        for (var i = 0; i < x.length && i < y.length; i++) {
            var diff = x[i].codePointAt(0) - y[i].codePointAt(0);
            if (diff) {
                return diff < 0 ? -1 : 1;
            }
        }
        return x.length < y.length ? -1 : x.length > y.length ? 1 : 0;
    }

    function compareDigits(a, b) {
        a = a.replace(/^0+/, "");
        b = b.replace(/^0+/, "");
        return a.length !== b.length ? (a.length < b.length ? -1 : 1) : compareText(a, b);
    }

    // Orders "第2章" before "第10章"; port of _natural_key.
    function compareNatural(a, b) {
        var x = a.split(/([0-9]+)/).filter(Boolean);
        var y = b.split(/([0-9]+)/).filter(Boolean);
        for (var i = 0; i < x.length && i < y.length; i++) {
            var xDigits = /^[0-9]/.test(x[i]);
            var yDigits = /^[0-9]/.test(y[i]);
            var diff = xDigits !== yDigits ? (xDigits ? -1 : 1)
                : xDigits ? compareDigits(x[i], y[i]) : compareText(x[i], y[i]);
            if (diff) {
                return diff;
            }
        }
        return x.length < y.length ? -1 : x.length > y.length ? 1 : 0;
    }

    function compareDecks(nameA, idA, nameB, idB) {
        return compareNatural(nameA, nameB) || compareText(nameA, nameB) || idA - idB;
    }

    // Pack title from [name, card count, id] of the decks that hold cards;
    // port of _title_for_decks.
    function titleForDecks(decks) {
        if (!decks.length) {
            return "";
        }
        if (decks.length > 1) {
            var paths = decks.map(function (deck) { return deck[0].split("::"); });
            var shortest = Math.min.apply(null, paths.map(function (parts) { return parts.length; }));
            var common = [];
            for (var i = 0; i < shortest; i++) {
                var part = paths[0][i];
                if (paths.some(function (parts) { return parts[i] !== part; })) {
                    break;
                }
                common.push(part);
            }
            var prefix = common.join("::").trim();
            if (prefix) {
                return prefix;
            }
        }
        return decks.slice().sort(function (a, b) {
            return b[1] - a[1] || compareText(a[0], b[0]) || a[2] - b[2];
        })[0][0];
    }

    function isReverse(model, cardOrd) {
        return model.kind === "short_answer" && (model.reverseOrds || []).indexOf(cardOrd) >= 0;
    }

    function importsTemplate(model, cardOrd) {
        // A cloze note's card ord is its cloze number minus one, not a second
        // template; a reverse template swaps front and back.
        return model.kind === "cloze" || cardOrd === 0 || isReverse(model, cardOrd);
    }

    // One Anki card as pack card fields, plus whether it refers to media; or
    // the reason it is skipped. The Android app uses this too.
    function convertCard(model, fields, cardOrd, mediaCatalog) {
        if (!importsTemplate(model, cardOrd)) {
            return "non_primary_template";
        }
        var reverse = isReverse(model, cardOrd);
        var cardHasMedia = false;
        var frontImages, backImages, front, back, cardFields;
        var frontSources, backSources, rawFront, rawBack;
        var optionsFrom = "";
        if (model.kind === "cloze") {
            var rendered = clozeCard(fields, model, cardOrd + 1);
            if (typeof rendered === "string") {
                return rendered;
            }
            frontSources = rendered.frontSources;
            backSources = rendered.backSources;
            rawFront = frontSources.join("");
            rawBack = backSources.join("");
            cardHasMedia = hasMedia(rawFront) || hasMedia(rawBack);
            frontImages = imageRefs(rawFront, mediaCatalog);
            backImages = imageRefs(rawBack, mediaCatalog);
            if (!rendered.front && !frontImages.length) {
                return "empty_front";
            }
            if (!rendered.back && !backImages.length) {
                return "empty_back";
            }
            cardFields = { type: "short_answer", front: rendered.front, back: rendered.back };
            if (rendered.expected.length === 1) {
                cardFields.expected_answers = rendered.expected;
            }
        } else if (model.kind === "choice") {
            frontSources = fieldsAt(fields, model.frontIndexes);
            backSources = fieldsAt(fields, model.backIndexes);
            rawFront = frontSources.join("");
            rawBack = backSources.join("");
            cardHasMedia = hasMedia(rawFront) || hasMedia(rawBack);
            frontImages = imageRefs(rawFront, mediaCatalog);
            backImages = imageRefs(rawBack, mediaCatalog);
            front = joinedText(fields, model.frontIndexes);
            var packed = model.packedOptionsIndex !== null;
            var rawOptions = packed
                ? packedOptionParts(field(fields, model.packedOptionsIndex))
                : model.optionIndexes.map(function (index) { return extractField(fields, index); });
            cardHasMedia = cardHasMedia || rawOptions.some(hasMedia);
            var everyOption = optionsWithImages(rawOptions, frontImages, mediaCatalog);
            var kept = [];
            everyOption.forEach(function (option, position) {
                if (option) {
                    kept.push(position);
                }
            });
            var options = kept.map(function (position) { return everyOption[position]; });
            optionsFrom = kept.map(function (position) { return rawOptions[position]; });
            // The answer counts all options, also those that are left out.
            var correct = correctIndices(field(fields, model.correctIndex), everyOption, packed)
                .map(function (position) { return kept.indexOf(position); });
            if (correct.indexOf(-1) >= 0) {
                correct = [];
            }
            var backParts = [];
            for (var bi = 0; bi < model.backIndexes.length; bi++) {
                var index = model.backIndexes[bi];
                var part;
                if (model.correctIndex !== null && index === model.correctIndex) {
                    part = correct.map(function (position) {
                        return optionLabel(position) + ". " + options[position];
                    }).join("、");
                } else {
                    part = clean(field(fields, index));
                }
                if (part) {
                    backParts.push(part);
                }
            }
            back = backParts.join("\n");
            if (!front && !frontImages.length) {
                return "empty_front";
            }
            if (options.filter(function (option) { return option !== MISSING_IMAGE; }).length < 2) {
                return "not_enough_options";
            }
            if (!correct.length) {
                return "unreadable_correct_answer";
            }
            if (!back) {
                back = "Correct option(s): " + correct.map(optionLabel).join(", ");
            }
            var mode = model.forcedMultiple || correct.length > 1 ? "multiple" : "single";
            cardFields = {
                type: "choice", mode: mode, front: front, back: back,
                options: options, correct_indices: correct,
            };
        } else {
            var frontIndexes = reverse ? model.backIndexes : model.frontIndexes;
            var backIndexes = reverse ? model.frontIndexes : model.backIndexes;
            frontSources = fieldsAt(fields, frontIndexes);
            backSources = fieldsAt(fields, backIndexes);
            rawFront = frontSources.join("");
            rawBack = backSources.join("");
            cardHasMedia = hasMedia(rawFront) || hasMedia(rawBack);
            frontImages = imageRefs(rawFront, mediaCatalog);
            backImages = imageRefs(rawBack, mediaCatalog);
            front = joinedText(fields, frontIndexes);
            back = joinedText(fields, backIndexes);
            // A side may be only images; it still needs one or the other.
            if (!front && !frontImages.length) {
                return "empty_front";
            }
            if (!back && !backImages.length) {
                return "empty_back";
            }
            var embedded = embeddedChoice(front, back, frontSources, backSources);
            if (embedded) {
                optionsFrom = front;
                cardFields = {
                    type: "choice",
                    mode: embedded[2].length > 1 ? "multiple" : "single",
                    front: embedded[0], back: back,
                    options: embedded[1], correct_indices: embedded[2],
                };
            } else {
                cardFields = { type: "short_answer", front: front, back: back };
                var typed = !reverse && model.typeAnswerIndex != null
                    ? clean(field(fields, model.typeAnswerIndex)) : null;
                if (typed) {
                    cardFields.expected_answers = [typed];
                }
            }
        }

        if (frontImages.length) {
            cardFields.front_images = frontImages;
        }
        if (backImages.length) {
            cardFields.back_images = backImages;
        }
        addMarks(cardFields, frontSources, backSources, optionsFrom);
        return { fields: cardFields, hasMedia: cardHasMedia };
    }

    function importFromDatabase(archive, database, options) {
        options = options || {};
        var ai = options.ai || {};
        var fieldMapping = options.fieldMapping || null;
        var title = options.title;

        var collection = readCollectionJson(database);
        if (collection.decksError) {
            throw AnkiError("collection decks JSON is invalid: invalid JSON");
        }
        if (collection.decks === null || typeof collection.decks !== "object" || Array.isArray(collection.decks)) {
            throw AnkiError("collection decks are not an object");
        }
        var decks = collection.decks;
        var detected = detectModels(collection.modelsText, fieldMapping);
        var supported = detected[0];
        var unsupported = detected[1];

        return archive.mediaCatalog().then(function (mediaCatalog) {
            var rows = collectRows(database);

            var skipped = {};
            function bump(reason) {
                skipped[reason] = (skipped[reason] || 0) + 1;
            }
            var cards = [];
            var mediaCards = 0;
            var mediaFiles = {};
            var deckNames = new Map();
            var deckCards = new Map();
            var deckMap = new Map();
            for (var r = 0; r < rows.length; r++) {
                var row = rows[r];
                var model = row.modelId != null ? supported[row.modelId] : undefined;
                if (!model) {
                    bump("unsupported_model");
                    continue;
                }
                var cardOrd = row.cardOrd || 0;
                if (!importsTemplate(model, cardOrd)) {
                    bump("non_primary_template");
                    continue;
                }
                var sourceDeck = row.originalDeckId || row.deckId;
                if (sourceDeck == null || deckName(decks, sourceDeck) === null) {
                    bump("missing_deck");
                    continue;
                }
                var fields = String(row.fields == null ? "" : row.fields).split("\x1f");
                var converted = convertCard(model, fields, cardOrd, mediaCatalog);
                if (typeof converted === "string") {
                    bump(converted);
                    continue;
                }
                var cardFields = converted.fields;

                var deviceDeckId;
                if (deckMap.has(sourceDeck)) {
                    deviceDeckId = deckMap.get(sourceDeck);
                } else {
                    deviceDeckId = deckMap.size + 1;
                    deckMap.set(sourceDeck, deviceDeckId);
                }
                var cardId = cards.length + 1;
                cards.push({
                    id: cardId,
                    source_card_id: row.cardId,
                    source_note_id: row.noteId,
                    deck_id: deviceDeckId,
                    tags: parseTags(row.tags),
                    type: cardFields.type,
                    mode: cardFields.mode,
                    front: cardFields.front,
                    back: cardFields.back,
                    options: cardFields.options,
                    correct_indices: cardFields.correct_indices,
                    expected_answers: cardFields.expected_answers,
                    front_images: cardFields.front_images,
                    back_images: cardFields.back_images,
                    front_marks: cardFields.front_marks,
                    back_marks: cardFields.back_marks,
                    options_marks: cardFields.options_marks,
                });
                if (converted.hasMedia) {
                    mediaCards += 1;
                }
                (cardFields.front_images || []).concat(cardFields.back_images || []).forEach(function (image) {
                    mediaFiles[image.name] = true;
                });
                deckNames.set(deviceDeckId, deckName(decks, sourceDeck) || ("Deck " + sourceDeck));
                if (!deckCards.has(deviceDeckId)) {
                    deckCards.set(deviceDeckId, []);
                }
                deckCards.get(deviceDeckId).push(cardId);
            }

            var skippedKeys = Object.keys(skipped).sort();
            var skippedReasons = {};
            skippedKeys.forEach(function (key) { skippedReasons[key] = skipped[key]; });
            if (!cards.length) {
                var detail = skippedKeys.map(function (key) {
                    return key + "=" + skipped[key];
                }).join(", ");
                var error = AnkiError(
                    "no importable cards in this .apkg (all notes were skipped or unsupported)" +
                    (detail ? ": " + detail : ""));
                error.report = {
                    total_cards: rows.length,
                    skipped_reasons: skippedReasons,
                    unsupported_models: unsupported.slice().sort(compareText),
                };
                throw error;
            }
            var orderedDecks = Array.from(deckNames.keys()).sort(function (a, b) {
                return compareDecks(deckNames.get(a), a, deckNames.get(b), b);
            }).map(function (deckId) {
                return { id: deckId, name: deckNames.get(deckId), card_ids: deckCards.get(deckId) };
            });
            var packTitle = (title || "").trim()
                || titleForDecks(Array.from(deckNames.keys()).map(function (deckId) {
                    return [deckNames.get(deckId), deckCards.get(deckId).length, deckId];
                }))
                || archive.fileName.replace(/\.[^.]*$/, "");
            var pack = {
                format: FORMAT_NAME,
                version: FORMAT_VERSION,
                title: packTitle,
                source: { type: "anki_apkg", file_name: archive.fileName },
                ai: ai,
                decks: orderedDecks,
                cards: cards,
                report: {
                    total_cards: rows.length,
                    imported_cards: cards.length,
                    skipped_cards: skippedKeys.reduce(function (sum, key) { return sum + skipped[key]; }, 0),
                    skipped_reasons: skippedReasons,
                    unsupported_models: unsupported.slice().sort(compareText),
                    scheduling: "reset_to_new",
                    html_conversion: "plain_text",
                    media_cards: mediaCards,
                    media_files: Object.keys(mediaFiles).length,
                },
            };
            return fillImageSizes(archive, mediaCatalog, cards).then(function () { return pack; });
        });
    }

    // Both start inside a promise so a synchronous throw (a wrong file
    // name, a new-format export) reaches the caller's .catch.
    function importApkg(fileBytes, fileName, options) {
        return Promise.resolve().then(function () {
            var archive = new ApkgArchive(fileBytes, fileName);
            return archive.readCollection().then(function (database) {
                return importFromDatabase(archive, database, options);
            });
        });
    }

    function inspectApkg(fileBytes, fileName) {
        return Promise.resolve().then(function () {
            return new ApkgInspector(new ApkgArchive(fileBytes, fileName)).read();
        });
    }

    // ------------------------------------------------------------------
    // Pack validation (port of kindle_cards.validate_package)
    // ------------------------------------------------------------------

    function text(value, label, required) {
        if (typeof value !== "string") {
            if (value == null && !required) {
                return "";
            }
            throw PackageError(label + " must be text");
        }
        value = value.trim();
        if (required && !value) {
            throw PackageError(label + " must not be empty");
        }
        return value;
    }

    function positiveInt(value, label) {
        if (typeof value === "boolean") {
            throw PackageError(label + " must be an integer");
        }
        var number = typeof value === "number" ? value
            : /^[-+]?\d+$/.test(String(value).trim()) ? Number(String(value).trim())
            : NaN;
        if (!isFinite(number)) {
            throw PackageError(label + " must be an integer");
        }
        number = Math.trunc(number);
        if (number < 1) {
            throw PackageError(label + " must be positive");
        }
        return number;
    }

    function mediaRefs(raw, label) {
        if (raw == null) {
            return [];
        }
        if (!Array.isArray(raw) || raw.length > MAX_IMAGES_PER_CARD) {
            throw PackageError(label + " must contain at most " + MAX_IMAGES_PER_CARD + " images");
        }
        var result = [];
        for (var i = 0; i < raw.length; i++) {
            var item = raw[i];
            var index = i + 1;
            var name, width, height;
            if (typeof item === "string") {
                name = text(item, label + " image " + index, true);
                width = 600;
                height = 400;
            } else if (item && typeof item === "object" && !Array.isArray(item)) {
                name = text(item.name, label + " image " + index + " name", true);
                width = item.width == null ? 600 : positiveInt(item.width, label + " image " + index + " width");
                height = item.height == null ? 400 : positiveInt(item.height, label + " image " + index + " height");
            } else {
                throw PackageError(label + " image " + index + " must be an object");
            }
            if (name === "." || name === ".." || name.indexOf("/") >= 0 || name.indexOf("\\") >= 0) {
                throw PackageError(label + " image " + index + " name must be a plain filename");
            }
            result.push({ name: name, width: width, height: height });
        }
        return result;
    }

    // [start, length, kind] in characters (code points) of `value`.
    function marksOf(raw, value, label, kinds) {
        if (raw == null) {
            return [];
        }
        if (!Array.isArray(raw) || raw.length > MAX_MARKS) {
            throw PackageError(label + " must be a list of at most " + MAX_MARKS + " marks");
        }
        var size = Array.from(value).length;
        return raw.map(function (mark) {
            if (!Array.isArray(mark) || mark.length !== 3 || !Number.isInteger(mark[0]) ||
                    !Number.isInteger(mark[1]) || mark[0] < 0 || mark[1] < 1 ||
                    mark[0] + mark[1] > size || (kinds || ["b", "sup", "sub"]).indexOf(mark[2]) < 0) {
                throw PackageError(label + " has an invalid mark");
            }
            return mark.slice();
        });
    }

    function validateAi(raw) {
        if (raw == null) {
            return {};
        }
        if (typeof raw !== "object" || Array.isArray(raw)) {
            throw PackageError("ai must be an object");
        }
        var allowed = ["endpoint", "model", "system_prompt", "profile_id", "api_key"];
        var unknown = Object.keys(raw).filter(function (key) {
            return allowed.indexOf(key) < 0;
        }).sort();
        if (unknown.length) {
            throw PackageError(
                "ai has unsupported fields; use the canonical api_key field for credentials");
        }
        var result = {};
        allowed.forEach(function (field) {
            var value = raw[field];
            if (value != null) {
                result[field] = text(value, "ai." + field, true);
            }
        });
        if ("endpoint" in result &&
            result.endpoint.indexOf("http://") !== 0 && result.endpoint.indexOf("https://") !== 0) {
            throw PackageError("ai.endpoint must use http:// or https://");
        }
        return result;
    }

    function validatePackage(pack) {
        if (!pack || typeof pack !== "object" || Array.isArray(pack)) {
            throw PackageError("package must be an object");
        }
        if ((pack.format !== "kindle-anki" && pack.format !== "folo-kindle-anki") || pack.version !== 1) {
            throw PackageError(
                "unsupported Kindle pack format " + JSON.stringify(pack.format) +
                " version " + JSON.stringify(pack.version));
        }
        var title = text(pack.title == null ? "Untitled deck" : pack.title, "title", true);
        var mediaDir = pack.media_dir;
        if (mediaDir != null) {
            mediaDir = text(mediaDir, "media_dir", true);
            if (mediaDir.indexOf("/") >= 0 || mediaDir.indexOf("\\") >= 0 ||
                mediaDir === "." || mediaDir === "..") {
                throw PackageError("media_dir must be a relative directory name");
            }
        }
        var rawDecks = pack.decks;
        var rawCards = pack.cards;
        if (!Array.isArray(rawDecks) || !Array.isArray(rawCards)) {
            throw PackageError("package must contain decks and cards arrays");
        }
        if (rawCards.length > MAX_CARDS) {
            throw PackageError("package has more than " + MAX_CARDS + " cards");
        }

        var decks = [];
        var deckIds = {};
        rawDecks.forEach(function (rawDeck, index) {
            var number = index + 1;
            if (!rawDeck || typeof rawDeck !== "object" || Array.isArray(rawDeck)) {
                throw PackageError("deck " + number + " must be an object");
            }
            var deckId = positiveInt(rawDeck.id, "deck " + number + " id");
            if (deckId in deckIds) {
                throw PackageError("duplicate deck id " + deckId);
            }
            deckIds[deckId] = true;
            var cardIds = (rawDeck.card_ids || []).map(function (cardId) {
                if (typeof cardId === "number" && isFinite(cardId)) {
                    return Math.trunc(cardId);
                }
                throw PackageError("deck " + deckId + " card_ids must be integers");
            });
            decks.push({
                id: deckId,
                name: text(rawDeck.name == null ? "Deck " + deckId : rawDeck.name, "deck " + deckId + " name", true),
                card_ids: cardIds,
            });
        });

        var cards = [];
        var cardIdsSeen = {};
        rawCards.forEach(function (rawCard, index) {
            var number = index + 1;
            if (!rawCard || typeof rawCard !== "object" || Array.isArray(rawCard)) {
                throw PackageError("card " + number + " must be an object");
            }
            var cardId = positiveInt(rawCard.id, "card " + number + " id");
            var deckId = positiveInt(rawCard.deck_id, "card " + cardId + " deck_id");
            if (cardId in cardIdsSeen) {
                throw PackageError("duplicate card id " + cardId);
            }
            if (!(deckId in deckIds)) {
                throw PackageError("card " + cardId + " refers to unknown deck " + deckId);
            }
            cardIdsSeen[cardId] = true;

            var cardType = rawCard.type;
            if (cardType !== "short_answer" && cardType !== "choice") {
                throw PackageError("card " + cardId + " type must be one of choice, short_answer");
            }
            var images = {};
            ["front_images", "back_images"].forEach(function (field) {
                images[field] = mediaRefs(rawCard[field], "card " + cardId + " " + field);
            });
            // A side's text may be empty only when that side has images.
            var card = {
                id: cardId,
                deck_id: deckId,
                type: cardType,
                front: text(rawCard.front, "card " + cardId + " front", !images.front_images.length),
                back: text(rawCard.back, "card " + cardId + " back", !images.back_images.length),
                tags: (rawCard.tags || []).map(function (tag) { return String(tag); }),
            };
            ["front_images", "back_images"].forEach(function (field) {
                if (images[field].length) {
                    card[field] = images[field];
                }
            });
            ["front", "back"].forEach(function (side) {
                var marks = marksOf(rawCard[side + "_marks"], card[side], "card " + cardId + " " + side + "_marks");
                if (marks.length) {
                    card[side + "_marks"] = marks;
                }
            });
            if (cardType === "short_answer") {
                var expected = rawCard.expected_answers == null ? [] : rawCard.expected_answers;
                if (!Array.isArray(expected)) {
                    throw PackageError("card " + cardId + " expected_answers must be an array");
                }
                card.expected_answers = expected.map(function (answer) {
                    return text(answer, "card " + cardId + " expected answer", true);
                });
            } else {
                var mode = rawCard.mode;
                if (mode !== "single" && mode !== "multiple") {
                    throw PackageError("card " + cardId + " choice mode must be single or multiple");
                }
                var options = rawCard.options;
                if (!Array.isArray(options) || options.length < 2 || options.length > MAX_OPTIONS) {
                    throw PackageError("card " + cardId + " must have between 2 and " + MAX_OPTIONS + " options");
                }
                card.mode = mode;
                card.options = options.map(function (option, optionIndex) {
                    return text(option, "card " + cardId + " option " + (optionIndex + 1), true);
                });
                var rawMarks = rawCard.options_marks;
                if (rawMarks != null) {
                    if (!Array.isArray(rawMarks) || rawMarks.length !== options.length) {
                        throw PackageError("card " + cardId + " options_marks needs one list per option");
                    }
                    var optionMarks = rawMarks.map(function (item, optionIndex) {
                        return marksOf(item, card.options[optionIndex], "card " + cardId + " options_marks", ["sup", "sub"]);
                    });
                    if (optionMarks.some(function (marks) { return marks.length; })) {
                        card.options_marks = optionMarks;
                    }
                }
                var correct = rawCard.correct_indices;
                if (!Array.isArray(correct) || !correct.length) {
                    throw PackageError("card " + cardId + " needs correct_indices");
                }
                var invalid = correct.some(function (index) {
                    return typeof index === "boolean" || !isFinite(index) ||
                        Math.trunc(index) !== index || index < 0 || index >= options.length;
                });
                if (invalid) {
                    throw PackageError("card " + cardId + " has an invalid correct index");
                }
                var unique = new Set(correct);
                if (unique.size !== correct.length) {
                    throw PackageError("card " + cardId + " has duplicate correct indices");
                }
                if (mode === "single" && correct.length !== 1) {
                    throw PackageError("card " + cardId + " single choice needs one correct index");
                }
                card.correct_indices = correct.slice();
            }
            ["source_card_id", "source_note_id"].forEach(function (field) {
                if (field in rawCard) {
                    card[field] = rawCard[field];
                }
            });
            cards.push(card);
        });

        var ai = validateAi(pack.ai);
        var normalizedDecks = decks.map(function (deck) {
            return {
                id: deck.id,
                name: deck.name,
                card_ids: cards.filter(function (card) { return card.deck_id === deck.id; })
                    .map(function (card) { return card.id; }),
            };
        });
        var normalized = {
            format: FORMAT_NAME,
            version: FORMAT_VERSION,
            title: title,
            source: "source" in pack ? pack.source : { type: "manual" },
            ai: ai,
            decks: normalizedDecks,
            cards: cards,
        };
        if (mediaDir != null) {
            normalized.media_dir = mediaDir;
        }
        return normalized;
    }

    // ------------------------------------------------------------------
    // JSON serialisation matching json.dumps(..., sort_keys=True, indent=2)
    // ------------------------------------------------------------------

    function dumpsSorted(value, level) {
        level = level || 0;
        var indent = new Array(level * 2 + 1).join(" ");
        var inner = new Array((level + 1) * 2 + 1).join(" ");
        if (value === null) {
            return "null";
        }
        var type = typeof value;
        if (type === "boolean") {
            return value ? "true" : "false";
        }
        if (type === "number") {
            return Number.isInteger(value) ? String(value) : String(value);
        }
        if (type === "string") {
            return JSON.stringify(value);
        }
        if (Array.isArray(value)) {
            if (!value.length) {
                return "[]";
            }
            return "[\n" + value.map(function (item) {
                return inner + dumpsSorted(item, level + 1);
            }).join(",\n") + "\n" + indent + "]";
        }
        var keys = Object.keys(value).sort();
        if (!keys.length) {
            return "{}";
        }
        return "{\n" + keys.map(function (key) {
            return inner + JSON.stringify(key) + ": " + dumpsSorted(value[key], level + 1);
        }).join(",\n") + "\n" + indent + "}";
    }

    // ------------------------------------------------------------------
    // Bundle writing (port of kindle_bundle.write_kindle_bundle)
    // ------------------------------------------------------------------

    var WINDOWS_RESERVED = {};
    ["CON", "PRN", "AUX", "NUL",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]
        .forEach(function (name) { WINDOWS_RESERVED[name] = true; });

    function safeStem(title, fallback) {
        var cleaned = String(title == null ? "" : title)
            .replace(/[\\/:*?"<>|\x00-\x1f]+/g, " ");
        cleaned = cleaned.replace(/\s+/g, " ").trim()
            .replace(/^[. ]+/, "").replace(/[. ]+$/, "");
        if (!cleaned) {
            return fallback || "kindle-anki";
        }
        if (cleaned.toUpperCase() in WINDOWS_RESERVED) {
            cleaned = "_" + cleaned;
        }
        cleaned = cleaned.slice(0, 80).replace(/[. ]+$/, "");
        return cleaned || fallback || "kindle-anki";
    }

    function packStem(fileName) {
        var name = String(fileName || "").split("/").pop().split("\\").pop();
        var suffixes = [PACK_SUFFIX, ".folo-kindle.json", ".kindle-anki", ".folo-kindle"];
        for (var i = 0; i < suffixes.length; i++) {
            if (name.slice(-suffixes[i].length) === suffixes[i]) {
                return name.slice(0, name.length - suffixes[i].length);
            }
        }
        var dot = name.lastIndexOf(".");
        return dot > 0 ? name.slice(0, dot) : name;
    }

    function writeKindleBundle(pack, archive, options) {
        options = options || {};
        var stem = safeStem(String(pack.title || "").trim(),
            packStem(options.fileName));
        var mediaName = stem + MEDIA_SUFFIX;
        var working = {};
        Object.keys(pack).forEach(function (key) { working[key] = pack[key]; });
        working.media_dir = mediaName;
        var normalized = validatePackage(working);
        if (normalized.ai && typeof normalized.ai === "object") {
            delete normalized.ai.api_key;
        }
        var jsonName = stem + PACK_SUFFIX;
        var jsonBytes = dumpsSorted(normalized) + "\n";

        var references = {};
        normalized.cards.forEach(function (card) {
            ["front_images", "back_images"].forEach(function (field) {
                (card[field] || []).forEach(function (image) {
                    references[image.name] = true;
                });
            });
        });
        return archive.mediaCatalog().then(function (catalog) {
            var byOutputName = {};
            Object.keys(catalog).forEach(function (sourceName) {
                var asset = catalog[sourceName];
                byOutputName[asset.name] = asset;
            });
            var names = Object.keys(references).sort();
            var reads = [];
            names.forEach(function (name) {
                var asset = byOutputName[name];
                if (asset) {
                    reads.push(archive.readFile(asset.archiveName).then(function (data) {
                        return { name: name, data: data };
                    }));
                }
            });
            return Promise.all(reads);
        }).then(function (media) {
            var total = 0;
            media.forEach(function (file) { total += file.data.length; });
            if (total > K.MAX_ZIP_ENTRY_BYTES * 4) {
                throw AnkiError("extracted media exceeds the total size limit");
            }
            media.sort(function (a, b) { return a.name < b.name ? -1 : a.name > b.name ? 1 : 0; });
            var writer = new K.ZipWriter();
            writer.add(jsonName, jsonBytes);
            media.forEach(function (file) {
                writer.add(mediaName + "/" + file.name, file.data);
            });
            return {
                stem: stem,
                jsonName: jsonName,
                mediaName: mediaName,
                zipName: stem + ZIP_SUFFIX,
                zipBytes: writer.finish(),
                extracted: media.length,
                cards: normalized.cards.length,
            };
        });
    }

    return {
        AnkiError: AnkiError,
        PackageError: PackageError,
        FORMAT_NAME: FORMAT_NAME,
        FORMAT_VERSION: FORMAT_VERSION,
        htmlToText: htmlToText,
        formulasToHtml: formulasToHtml,
        decodeEntities: decodeEntities,
        detectModels: detectModels,
        convertCard: convertCard,
        clean: clean,
        addMarks: addMarks,
        imageRefs: imageRefs,
        correctIndices: correctIndices,
        embeddedChoice: embeddedChoice,
        packedOptionParts: packedOptionParts,
        packedOptions: packedOptions,
        expectedAnswers: expectedAnswers,
        renderCloze: renderCloze,
        safeStem: safeStem,
        packStem: packStem,
        validatePackage: validatePackage,
        dumpsSorted: dumpsSorted,
        openArchive: function (fileBytes, fileName) {
            return new ApkgArchive(fileBytes, fileName);
        },
        importApkg: importApkg,
        inspectApkg: inspectApkg,
        writeKindleBundle: writeKindleBundle,
    };
});

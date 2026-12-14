// symbol-dependent settings
bool   g_isNas;
double g_minPts, g_maxPts;
int    g_tfSec, g_nAbove, g_nBelow;


MqlRates g_rt[];
datetime g_tt[]; double g_oo[], g_hh[], g_ll[], g_cc[]; long g_vv[];
datetime g_lastProcT = 0;

// stores of closed bars: chart bars (5m) + self-built 15m bars
datetime T5[];  double O5[],  H5[],  L5[],  C5[];
datetime T15[]; double O15[], H15[], L15[], C15[];

// candidate store
double   cTop[], cBot[];
double   g_planSeedTop[2], g_planSeedBot[2]; // primary lower support / upper resistance
string   g_entryBoxes="",g_entryBoxMode="";
datetime g_entryBoxAt=0;
datetime cT[];
int      cKind[], cSec[];

// drawing
string   g_all[], g_prov[];
long     g_objId = 0;
datetime g_rightT = 0;

// state
int      g_doneDay = -1;
int      g_lastProc = -1;
datetime g_lastBarTime = 0;
bool     g_live = false;
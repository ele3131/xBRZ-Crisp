// Canonical D4 corner-vector helpers (corners: x=TL, y=TR, z=BR, w=BL)
vec4 rotCW(vec4 v)  { return v.wxyz; }
vec4 rotCCW(vec4 v) { return v.yzwx; }
vec4 opp4(vec4 v)   { return v.zwxy; }

// Same-corner index in the 4 cardinal neighbors (B=up, D=left, F=right, H=down)
// V = vertical-first (B, F, H, D); H = horizontal-first (D, B, F, H)
vec4 cardSameV(vec4 iB, vec4 iD, vec4 iF, vec4 iH) { return vec4(iB.x, iF.y, iH.z, iD.w); }
vec4 cardSameH(vec4 iB, vec4 iD, vec4 iF, vec4 iH) { return vec4(iD.x, iB.y, iF.z, iH.w); }

// Opposite-corner index (index + 2 mod 4) in each cardinal neighbor, i.e. the corner at the opposite end of the shared edge
vec4 cardOppV(vec4 iB, vec4 iD, vec4 iF, vec4 iH)  { return vec4(iB.z, iF.w, iH.x, iD.y); }
vec4 cardOppH(vec4 iB, vec4 iD, vec4 iF, vec4 iH)  { return vec4(iD.z, iB.w, iF.x, iH.y); }

// Opposite-corner index in the 4 diagonal neighbors (row-major args: A=TL, C=TR, G=BL, I=BR)
vec4 diagOpp(vec4 iA, vec4 iC, vec4 iG, vec4 iI)   { return vec4(iA.z, iC.w, iI.x, iG.y); }

// Pick cardinal opposite-corner word by sel (0 = H/steep side, 1 = V/shallow side)
vec4 pickCard4(vec4 iB, vec4 iD, vec4 iF, vec4 iH, vec4 sel)
{
  return mix(cardOppH(iB, iD, iF, iH), cardOppV(iB, iD, iF, iH), sel);
}

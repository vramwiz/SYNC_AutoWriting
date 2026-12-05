unit AutoWriting_Pen;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// ペン先を原点とする筆記具の断面、材質、光源に応じた面の色を求める。

interface

uses AutoWriting_Types;

const
  AW_PEN_SHAFT_RISE = 0.55;

type
  TPenLight = record
    Along,Across,Front,HalfAlong,HalfAcross,HalfFront: Double;
  end;

function PenLength(Pen: TPenKind): Double;
function PenMaxWidth(Pen: TPenKind): Double;
function PenGripDistance(Pen: TPenKind): Double;
// Uは軸方向の距離。断面の中心と半幅を拡大前のピクセルで返す。
procedure PenCrossSection(Pen: TPenKind; U: Double; out Center,Width: Double);
// 光源を軸方向と横方向の座標へ変換する。Sideは左手のとき-1。
function PenLight(LightX,LightY,AxisX,AxisY,Side: Double): TPenLight;
// RGBが0なら輪郭の外。Depthは同じサンプルにある手との奥行き比較に使用する。
function SamplePen(Pen: TPenKind; U,V,Len: Double; const Light: TPenLight;
  out Depth: Double): Cardinal;
// 拡大時に、縁や材質の境界から離れた単色の軸だけ画素中心の色を返す。
function TrySamplePenBody(Pen: TPenKind; U,V,Margin,Len: Double; const Light: TPenLight;
  out Color: Cardinal): Boolean; inline;

implementation

uses System.Math;

type
  TPenSection = record
    Center,Width: Double;
  end;

const
  SectionsPerPixel = 8;
  MaxSection = 124*SectionsPerPixel;

var
  Sections: array[TPenKind,0..MaxSection] of TPenSection;

function PenLength(Pen: TPenKind): Double;
begin
  if Pen=pkQuill then Result:=124 else Result:=78;
end;

function PenMaxWidth(Pen: TPenKind): Double;
begin
  if Pen=pkQuill then Result:=24 else Result:=5.5;
end;

function PenGripDistance(Pen: TPenKind): Double;
begin
  case Pen of
    pkPencil,pkBallpoint: Result:=21;
    pkBrush: Result:=28;
    pkQuill: Result:=18;
  else
    Result:=23;
  end;
end;

function SectionShape(Pen: TPenKind; U,Len: Double): TPenSection;
var T,Cap: Double;
begin
  Result.Center:=0;
  case Pen of
    pkPencil:
      if U<10 then Result.Width:=U*0.4
      else if (U>=64) and (U<70) then Result.Width:=4.1
      else Result.Width:=4;
    pkBallpoint:
      begin
        Result.Width:=Min(3.5,0.6+U*0.38);
        if U>74 then Result.Width:=2.8;
      end;
    pkFountain:
      if U<10 then Result.Width:=Min(U*0.49,3.8)
      else if U<14 then Result.Width:=3.8-(U-10)*0.28
      else Result.Width:=4.5;
    pkBrush:
      if U<20 then Result.Width:=Sin(U/31*Pi)*4.5 else Result.Width:=2.8;
    pkQuill:
      if U<24 then Result.Width:=Min(1.4,0.15+U*0.25)
      else
      begin
        T:=(U-24)/100;
        Result.Center:=-6*T*T-4*Sin(Pi*T);
        Result.Width:=0.4+16*Power(Max(0.0,Sin(Pi*T)),0.85);
      end;
  else
    Result.Width:=0;
  end;
  // 軸の末端を楕円で閉じる。羽根は末端まで細くなっている。
  if (Pen<>pkQuill) and (U>Len-2.2) then
  begin
    Cap:=(U-Len+2.2)/2.2;
    Result.Width:=Result.Width*Sqrt(Max(0.0,1-Sqr(Cap)));
  end;
end;

procedure InitializeSections;
var Pen: TPenKind; I,Last: Integer; Len: Double;
begin
  for Pen:=Low(TPenKind) to High(TPenKind) do
  begin
    Len:=PenLength(Pen);
    Last:=Round(Len*SectionsPerPixel);
    for I:=0 to Last do Sections[Pen,I]:=SectionShape(Pen,I/SectionsPerPixel,Len);
  end;
end;

procedure SectionIndices(U,Len: Double; out I: Integer; out Fraction: Double); inline;
begin
  Fraction:=U*SectionsPerPixel;
  I:=Trunc(Fraction);
  if U=Len then Dec(I);
  Fraction:=Fraction-I;
end;

procedure PenCrossSection(Pen: TPenKind; U: Double; out Center,Width: Double);
var I: Integer; T,Len: Double;
begin
  Len:=PenLength(Pen);
  SectionIndices(EnsureRange(U,0.0,Len),Len,I,T);
  Center:=Sections[Pen,I].Center+(Sections[Pen,I+1].Center-Sections[Pen,I].Center)*T;
  Width:=Sections[Pen,I].Width+(Sections[Pen,I+1].Width-Sections[Pen,I].Width)*T;
end;

function PenLight(LightX,LightY,AxisX,AxisY,Side: Double): TPenLight;
var InverseLength: Double;
begin
  InverseLength:=1/Sqrt(Sqr(LightX)+Sqr(LightY)+Sqr(200.0));
  Result.Along:=(LightX*AxisX+LightY*AxisY)*InverseLength;
  Result.Across:=(-LightX*AxisY+LightY*AxisX)*Side*InverseLength;
  Result.Front:=200*InverseLength;
  // 視線は画面の正面。Blinn–Phongのハーフベクトルはフレーム内で共通。
  InverseLength:=1/Sqrt(2+2*Result.Front);
  Result.HalfAlong:=Result.Along*InverseLength;
  Result.HalfAcross:=Result.Across*InverseLength;
  Result.HalfFront:=(1+Result.Front)*InverseLength;
end;

function PenMaterial(Pen: TPenKind; U,V,Q,Width: Double; out Gloss,Relief: Double): Cardinal;
var Rib,Barb: Double;
begin
  Gloss:=0.12; Relief:=0;
  case Pen of
    pkPencil:
      begin
        Result:=$E9B949;
        if U<11 then begin Result:=$D5AC76; Gloss:=0.04 end;
        if U<3 then begin Result:=$414147; Gloss:=0.09 end;
        if (U>=64) and (U<70) then
        begin
          Result:=$B1BBC1; Gloss:=0.57;
          if Frac(U/2)<0.3 then Result:=$7E8A93;
        end;
        if U>=70 then begin Result:=$D9838A; Gloss:=0.06 end;
      end;
    pkBallpoint:
      begin
        Result:=$34679C; Gloss:=0.31;
        if U<8 then begin Result:=$A6AFBC; Gloss:=0.64 end
        else if (U<23) and (Frac(U/2.4)<0.19) then Result:=$2C5989;
        if U<2 then begin Result:=$34363F; Gloss:=0.19 end;
        if U>74 then Result:=$29476B;
        if (U>52) and (U<72) and (V< -1.1) and (V> -2.35) then
        begin Result:=$6297C8; Gloss:=0.40 end;
      end;
    pkFountain:
      begin
        Result:=$343348; Gloss:=0.38;
        if (U<14) or ((U>=18) and (U<20.5)) or ((U>=72) and (U<73.4)) then
        begin Result:=$D7AF59; Gloss:=0.66 end;
        if (U<2) or ((U<9) and (Abs(V)<0.19)) or
          (Sqr(U-9)+Sqr(V)<0.42) then
        begin Result:=$2B282F; Gloss:=0.13 end;
      end;
    pkBrush:
      begin
        Result:=$9A6B42; Gloss:=0.23;
        if U<20 then
        begin
          Result:=$423640; Gloss:=0.10;
          if Frac((Q+Width)*1.4+U*0.045)<0.24 then Result:=$2D252D;
        end
        else if U<25 then begin Result:=$AD8D6A; Gloss:=0.51 end;
      end;
    pkQuill:
      begin
        if U<24 then
        begin
          Result:=$C8B38B; Gloss:=0.22;
          if U<3 then Result:=$514136;
        end
        else
        begin
          Rib:=V+6*Sqr((U-24)/100);
          Barb:=Frac((U-Abs(Rib)*1.1)/6);
          Result:=$F5EEDB; Gloss:=0.09;
          if Rib<0 then Result:=$FCF8EB;
          if Abs(Barb-0.5)<0.08 then Result:=$D6C9AA;
          if Abs(Q)>Width-0.65 then Result:=$AE9E7D;
          if Abs(Rib)<0.65 then
          begin Result:=$B59A6C; Gloss:=0.24 end
          else
            Relief:=(Barb-0.5)*0.07;
          if (U>36) and (Abs(Q)>Width*0.72) and (Frac((U-Abs(Q)*0.8)/13)<0.09) then Exit(0);
        end;
      end;
  else
    Result:=0;
  end;
end;

function ShadeChannel(Value: Cardinal; Diffuse,Glow: Double): Cardinal; inline;
begin
  Result:=Round((Value and 255)*Diffuse+Glow);
  if Result>255 then Result:=255;
end;

function SamplePen(Pen: TPenKind; U,V,Len: Double; const Light: TPenLight;
  out Depth: Double): Cardinal;
var I: Integer; Base: Cardinal;
  A,B: TPenSection;
  T,Q,Width,Flatten,Along,Across,Front,NormalScale,Diffuse,Gloss,Glint,Relief: Double;
begin
  Depth:=0;
  if (U<0) or (U>Len) then Exit(0);
  SectionIndices(U,Len,I,T);
  A:=Sections[Pen,I]; B:=Sections[Pen,I+1];
  Width:=A.Width+(B.Width-A.Width)*T;
  Q:=V-(A.Center+(B.Center-A.Center)*T);
  if (Width<=0) or (Abs(Q)>Width) then Exit(0);
  Base:=PenMaterial(Pen,U,V,Q,Width,Gloss,Relief);
  if Base=0 then Exit(0);
  Flatten:=1;
  if (Pen=pkQuill) and (U>=24) then Flatten:=0.095;
  Across:=Q/Width;
  Front:=Sqrt(Max(0.0,1-Sqr(Across)));
  Depth:=Flatten*Width*Front;
  // 楕円断面の前面をサンプリングする。幅が変化する先端や末端にも軸方向の法線が付く。
  Along:=-Flatten*SectionsPerPixel*(B.Width-A.Width+Across*(B.Center-A.Center));
  Across:=Across*Flatten+Relief;
  if (Along<>0) or (Flatten<>1) or (Relief<>0) then
  begin
    NormalScale:=1/Sqrt(Max(1E-12,Sqr(Along)+Sqr(Across)+Sqr(Front)));
    Along:=Along*NormalScale; Across:=Across*NormalScale; Front:=Front*NormalScale;
  end;
  Diffuse:=0.50+0.43*Max(0.0,Light.Along*Along+Light.Across*Across+Light.Front*Front)+0.12*Front;
  Glint:=Max(0.0,Light.HalfAlong*Along+Light.HalfAcross*Across+Light.HalfFront*Front);
  Glint:=Gloss*Sqr(Sqr(Sqr(Glint)));
  Diffuse:=Diffuse*(1-Glint);
  Glint:=Glint*255;
  Result:=(ShadeChannel(Base shr 16,Diffuse,Glint) shl 16) or
    (ShadeChannel(Base shr 8,Diffuse,Glint) shl 8) or ShadeChannel(Base,Diffuse,Glint);
end;

function TrySamplePenBody(Pen: TPenKind; U,V,Margin,Len: Double; const Light: TPenLight;
  out Color: Cardinal): Boolean;
var First,Last,Core,Depth: Double;
begin
  case Pen of
    pkPencil: begin First:=11; Last:=63.875; Core:=3.2 end;
    pkBallpoint: begin First:=23; Last:=52; Core:=2.8 end;
    pkFountain: begin First:=20.5; Last:=72; Core:=3.6 end;
    pkBrush: begin First:=25; Last:=75; Core:=2.2 end;
  else Exit(False);
  end;
  if (U<=First+Margin) or (U>=Last-Margin) or (Abs(V)+Margin>=Core) then Exit(False);
  Color:=SamplePen(Pen,U,V,Len,Light,Depth);
  Result:=Color<>0;
end;

initialization
  InitializeSections;
end.

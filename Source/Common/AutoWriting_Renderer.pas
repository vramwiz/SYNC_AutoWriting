unit AutoWriting_Renderer;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 文字配置・距離ベースのタイムライン・RGBA描画をプレビューと本体で共有する。
// すべて時刻から直接評価する。出力拡大率は距離・完了時刻に影響しない。

interface

uses System.Types, AutoWriting_Types, AutoWriting_Fonts, AutoWriting_Hand;

type
  TPlacedGlyph = record
    // Glyphはフォントエンジンから借用する。配置の再構築前に参照を破棄する。
    Glyph: TWritingGlyph;
    X,Y,Scale,StartDistance,EndDistance: Double;
  end;
  TPenSegment = record
    A,B: TPointF;
    StartDistance,Length: Double;
    Down: Boolean;
  end;
  TWritingRenderer = class
  private
    type TCharacterMove = record
      StartDistance, Length, PreviousMoveDistance: Double;
    end;
  private
    FEngine: TWritingFontEngine;
    FHand: TWritingHand;
    FPenLayer: TWritingPixels;
    FKey: string;
    FRevision: Integer;
    FGlyphs: TArray<TPlacedGlyph>;
    FSegments: TArray<TPenSegment>;
    FBounds: TRectF;
    FTotalDistance, FTotalMoveDistance: Double;
    FCharacterMoves: TArray<TCharacterMove>;
    procedure BuildLayout(const S: TWritingSettings);
    function DistanceAtTime(Time: Double; const S: TWritingSettings): Double;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Prepare(const S: TWritingSettings);
    // 画と画間の移動、文字間の移動を指定された速度で計算する（秒）。
    function Duration(const S: TWritingSettings): Double;
    // Input=nilで透明背景。入力は借用し、Outputはレンダラー呼出側が所有する。
    procedure Render(const Input: TWritingPixels; Width,Height: Integer;
      Time: Double; const S: TWritingSettings; var Output: TWritingPixels);
    // 拡大前の座標と持上げ割合0..1を返す。筆記完了後はFalse。
    function PenAt(Distance: Double; out Position: TPointF; out Lift: Double): Boolean;
    property Engine: TWritingFontEngine read FEngine;
    property TotalDistance: Double read FTotalDistance;
    property Bounds: TRectF read FBounds;
    property PlacedGlyphs: TArray<TPlacedGlyph> read FGlyphs;
  end;

{$IFDEF AW_PROFILE}
type
  TWritingRenderProfile = record
    Frames,LayoutTicks,ClearTicks,InkTicks,ShadowTicks,PenTicks,PenPixels,ShadowPixels: Int64;
  end;
// 検査ビルドだけの呼出し元所有バッファへ、現在スレッドの集計値を返す。
procedure ResetWritingRenderProfile; cdecl;
procedure ReadWritingRenderProfile(out Profile: TWritingRenderProfile); cdecl;
procedure SetWritingProfileFullScan(Enabled: Integer); cdecl;
{$ENDIF}

implementation

uses System.SysUtils, System.Math, System.Generics.Collections, AviUtl2FilterTypes, AutoWriting_Learning, AutoWriting_Pen
  {$IFDEF AW_PROFILE}, System.Diagnostics{$ENDIF};

const
  ShadowStepsPerUnit = 64;
  ShadowResponseSize = 80*ShadowStepsPerUnit;

var
  ShadowResponse: array[0..ShadowResponseSize] of Double;

{$IFDEF AW_PROFILE}
threadvar RenderProfile: TWritingRenderProfile;
  ProfileFullScan: Boolean;
procedure ResetWritingRenderProfile; cdecl;
begin FillChar(RenderProfile,SizeOf(RenderProfile),0) end;
procedure ReadWritingRenderProfile(out Profile: TWritingRenderProfile); cdecl;
begin Profile:=RenderProfile end;
procedure SetWritingProfileFullScan(Enabled: Integer); cdecl;
begin ProfileFullScan:=Enabled<>0 end;
{$ENDIF}

constructor TWritingRenderer.Create;
begin inherited; FEngine:=TWritingFontEngine.Create; FRevision:=-1 end;

destructor TWritingRenderer.Destroy;
begin FHand.Free; FEngine.Free; inherited end;

procedure TWritingRenderer.Prepare(const S: TWritingSettings);
var Key: string; LayoutSettings: TWritingSettings;
begin
  // 速度は経路距離から時刻を求める段階で使い、組版キー（詳細JSON）へ含めない。
  // 筆記具のサイズ・角度・光源もフレームごとに変えられる。
  LayoutSettings:=S; LayoutSettings.PenSizePx:=0; LayoutSettings.LegacyPenSize:=0;
  LayoutSettings.PenAngle:=0; LayoutSettings.LightX:=0; LayoutSettings.LightY:=0;
  Key:=S.Text+'|'+SettingsJSON(LayoutSettings);
  if (Key=FKey) and (FRevision=LearningRevision) then Exit;
  FKey:=''; FRevision:=-1;
  FGlyphs:=nil; FSegments:=nil; FCharacterMoves:=nil; FEngine.Configure(S); BuildLayout(S);
  FKey:=Key; FRevision:=LearningRevision;
end;

procedure TWritingRenderer.BuildLayout(const S: TWritingSettings);
var Characters: TArray<string>; C: string; G: TWritingGlyph; PG: TPlacedGlyph;
  Placed: TList<TPlacedGlyph>; Segments: TList<TPenSegment>; Seg: TPenSegment;
  CharacterMoves: TList<TCharacterMove>; CharacterMove: TCharacterMove;
  CursorX,CursorY,Size,Ratio,Cell,LocalStart,StrokeStart,MoveStart,PosX,PosY: Double;
  Last,A,B: TPointF; HavePen,HaveBounds,GlyphHasPen: Boolean; I,J: Integer;
  procedure AddSegment(const P1,P2: TPointF; Down: Boolean; MinLength: Double=0);
  begin
    Seg.A:=P1; Seg.B:=P2; Seg.Length:=Max(MinLength,Distance(P1,P2));
    Seg.StartDistance:=FTotalDistance; Seg.Down:=Down;
    if Seg.Length>0 then begin Segments.Add(Seg); FTotalDistance:=FTotalDistance+Seg.Length end;
  end;
begin
  Placed:=nil; Segments:=nil; CharacterMoves:=nil;
  try
    Placed:=TList<TPlacedGlyph>.Create; Segments:=TList<TPenSegment>.Create;
    CharacterMoves:=TList<TCharacterMove>.Create;
    FTotalDistance:=0; FTotalMoveDistance:=0; FBounds:=TRectF.Empty; CursorX:=0; CursorY:=0;
    HavePen:=False; HaveBounds:=False; Last:=PointF(0,0);
    Size:=SafeNumber(S.FontSize,80,12,256); Characters:=UnicodeCharacters(S.Text);
    for C in Characters do
    begin
      if C=#10 then
      begin
        if S.Vertical then begin CursorX:=CursorX-Size*(1+S.LineGap); CursorY:=0 end
        else begin CursorX:=0; CursorY:=CursorY+Size*(1+S.LineGap) end;
        Continue;
      end;
      G:=FEngine.Glyph(C); Ratio:=S.Ratios[CharacterKind(C)];
      PG:=Default(TPlacedGlyph); PG.Glyph:=G; PG.Scale:=Size*Ratio/AW_EM;
      Cell:=G.Advance*PG.Scale;
      PG.X:=CursorX+G.OriginX*PG.Scale;
      PG.Y:=CursorY+Size*0.88-G.OriginY*PG.Scale;
      if S.Vertical then
      begin
        PG.X:=CursorX+(Size-Cell)/2+G.OriginX*PG.Scale;
        PG.Y:=CursorY+Size*0.88-G.OriginY*PG.Scale;
        if (C='。') or (C='、') or (C='，') or (C='．') then
        begin PG.X:=PG.X+Size*0.5; PG.Y:=PG.Y-Size*0.55 end;
      end;
      if (G.Width>0) and (G.Height>0) then
      begin
        PosX:=PG.X+G.Width*PG.Scale; PosY:=PG.Y+G.Height*PG.Scale;
        if not HaveBounds then
        begin FBounds:=RectF(PG.X,PG.Y,PosX,PosY); HaveBounds:=True end
        else begin
          FBounds.Left:=Min(FBounds.Left,PG.X); FBounds.Top:=Min(FBounds.Top,PG.Y);
          FBounds.Right:=Max(FBounds.Right,PosX); FBounds.Bottom:=Max(FBounds.Bottom,PosY);
        end;
      end;
      LocalStart:=FTotalDistance; GlyphHasPen:=False;
      for I:=0 to High(G.Strokes) do
      begin
        if Length(G.Strokes[I].Points)=0 then Continue;
        A:=G.Strokes[I].Points[0]; A:=PointF(PG.X+A.X*PG.Scale,PG.Y+A.Y*PG.Scale);
        if HavePen then
        begin
          MoveStart:=FTotalDistance;
          AddSegment(Last,A,False);
          if not GlyphHasPen and (FTotalDistance>MoveStart) then
          begin
            CharacterMove.StartDistance:=MoveStart;
            CharacterMove.Length:=FTotalDistance-MoveStart;
            CharacterMove.PreviousMoveDistance:=FTotalMoveDistance;
            CharacterMoves.Add(CharacterMove);
            FTotalMoveDistance:=FTotalMoveDistance+CharacterMove.Length;
          end;
        end;
        if not GlyphHasPen then LocalStart:=FTotalDistance;
        StrokeStart:=FTotalDistance;
        for J:=1 to High(G.Strokes[I].Points) do
        begin
          B:=G.Strokes[I].Points[J]; B:=PointF(PG.X+B.X*PG.Scale,PG.Y+B.Y*PG.Scale);
          AddSegment(A,B,True); A:=B;
        end;
        // 点も一定距離を使う。ゼロ長画で時間が消えないようにする。
        if FTotalDistance-StrokeStart<G.Strokes[I].Length*PG.Scale then
          AddSegment(A,A,True,G.Strokes[I].Length*PG.Scale-(FTotalDistance-StrokeStart));
        Last:=A; HavePen:=True; GlyphHasPen:=True;
      end;
      PG.StartDistance:=LocalStart; PG.EndDistance:=FTotalDistance; Placed.Add(PG);
      if S.Vertical then CursorY:=CursorY+Size+Size*S.LetterGap
      else CursorX:=CursorX+Cell+Size*S.LetterGap;
    end;
    FGlyphs:=Placed.ToArray; FSegments:=Segments.ToArray; FCharacterMoves:=CharacterMoves.ToArray;
  finally CharacterMoves.Free; Segments.Free; Placed.Free end;
end;

function WritingMoveSpeed(const S: TWritingSettings; Speed: Double): Double;
begin
  Result:=SafeNumber(S.MoveSpeed,0,0,10000);
  if Result=0 then Result:=Speed else Result:=Max(1,Result);
end;

function TWritingRenderer.Duration(const S: TWritingSettings): Double;
var Speed, MoveSpeed: Double;
begin
  Prepare(S); Speed:=SafeNumber(S.Speed,240,1,10000); MoveSpeed:=WritingMoveSpeed(S,Speed);
  if (Speed=MoveSpeed) or (FTotalMoveDistance=0) then Exit(FTotalDistance/Speed);
  Result:=(FTotalDistance-FTotalMoveDistance)/Speed+FTotalMoveDistance/MoveSpeed;
end;

function TWritingRenderer.DistanceAtTime(Time: Double; const S: TWritingSettings): Double;
var Speed, MoveSpeed, Ratio, Extra, Start, D: Double; L,R,M: Integer; Gap: TCharacterMove;
begin
  Speed:=SafeNumber(S.Speed,240,1,10000); D:=SafeNumber(Time,0,0,1E12)*Speed;
  MoveSpeed:=WritingMoveSpeed(S,Speed);
  if (MoveSpeed=Speed) or (Length(FCharacterMoves)=0) then Exit(D);

  // 秒を筆記速度相当の距離に換算し、文字間移動の分だけ補正して元の経路距離へ戻す。
  Ratio:=Speed/MoveSpeed; Extra:=Ratio-1;
  L:=0; R:=Length(FCharacterMoves);
  while L<R do
  begin
    M:=(L+R) div 2; Gap:=FCharacterMoves[M];
    if Gap.StartDistance+Gap.PreviousMoveDistance*Extra+Gap.Length*Ratio<=D then L:=M+1 else R:=M;
  end;
  if L=Length(FCharacterMoves) then Exit(D-FTotalMoveDistance*Extra);
  Gap:=FCharacterMoves[L]; Start:=Gap.StartDistance+Gap.PreviousMoveDistance*Extra;
  if D<Start then Result:=D-Gap.PreviousMoveDistance*Extra
  else Result:=Gap.StartDistance+(D-Start)/Ratio;
end;

function TWritingRenderer.PenAt(Distance: Double; out Position: TPointF; out Lift: Double): Boolean;
var L,R,M: Integer; T: Double; Seg: TPenSegment;
begin
  Result:=(Distance>=0) and (Distance<FTotalDistance) and (Length(FSegments)>0);
  Position:=PointF(0,0); Lift:=0; if not Result then Exit;
  L:=0; R:=High(FSegments);
  while L<R do
  begin
    M:=(L+R) div 2;
    if FSegments[M].StartDistance+FSegments[M].Length<=Distance then L:=M+1 else R:=M;
  end;
  Seg:=FSegments[L]; T:=EnsureRange((Distance-Seg.StartDistance)/Max(1E-9,Seg.Length),0.0,1.0);
  Position:=PointF(Seg.A.X+(Seg.B.X-Seg.A.X)*T,Seg.A.Y+(Seg.B.Y-Seg.A.Y)*T);
  if not Seg.Down then Lift:=Sin(Pi*T);
end;

procedure Blend(var Dest: TPIXEL_RGBA; Color: Cardinal; Alpha: Integer);
var DA,OutA: Integer;
begin
  Alpha:=EnsureRange(Alpha,0,255); if Alpha=0 then Exit;
  if (Dest.A=0) or (Alpha=255) then
  begin
    Dest.R:=(Color shr 16) and 255; Dest.G:=(Color shr 8) and 255;
    Dest.B:=Color and 255; Dest.A:=Alpha;
    Exit;
  end;
  if Dest.A=255 then
  begin
    DA:=255-Alpha;
    Dest.R:=(Integer((Color shr 16) and 255)*Alpha+Integer(Dest.R)*DA+127) div 255;
    Dest.G:=(Integer((Color shr 8) and 255)*Alpha+Integer(Dest.G)*DA+127) div 255;
    Dest.B:=(Integer(Color and 255)*Alpha+Integer(Dest.B)*DA+127) div 255;
    Exit;
  end;
  DA:=(Integer(Dest.A)*(255-Alpha)+127) div 255; OutA:=Alpha+DA;
  Dest.R:=(Integer((Color shr 16) and 255)*Alpha+Integer(Dest.R)*DA+OutA div 2) div OutA;
  Dest.G:=(Integer((Color shr 8) and 255)*Alpha+Integer(Dest.G)*DA+OutA div 2) div OutA;
  Dest.B:=(Integer(Color and 255)*Alpha+Integer(Dest.B)*DA+OutA div 2) div OutA;
  Dest.A:=OutA;
end;

// GroundTipは紙面上のペン先。軸の各断面の高さを光源方向へ平行投影する。
// ペン先の接触時は影も同一点。軸の後端ほど高く、投影距離とぼかしが増える。
// 光源XYはペン先基準、高さ200固定の方向光。画面上ではY正が下。
// 筆記具モデルの倍率を筆記具・手・影で共有する。全長の指定は拡大率100%を基準とする。
function PenModelScale(const S: TWritingSettings; Length: Double): Double;
var SizePx: Double;
begin
  SizePx:=SafeNumber(S.PenSizePx,0,0,AW_PEN_SIZE_MAX_PX);
  if SizePx>0 then Exit(SizePx/Length);
  if S.LegacyPenSize>0 then Exit(SafeNumber(S.LegacyPenSize,1,0.3,3));
  Result:=AW_PEN_SIZE_DEFAULT_PX/Length;
end;

function ShadowFalloff(Value: Double): Double; inline;
var At: Double; Index: Integer;
begin
  At:=(Value+40)*ShadowStepsPerUnit;
  Index:=Trunc(At);
  if Index=ShadowResponseSize then Exit(ShadowResponse[Index]);
  Result:=ShadowResponse[Index]+(ShadowResponse[Index+1]-ShadowResponse[Index])*(At-Index);
end;

function DrawPenShadow(var Output: TWritingPixels; W,H: Integer; const GroundTip: TPointF;
  const S: TWritingSettings; GlobalScale,Opacity,Lift: Double): TRect;
var TipHeight,Height,Scale,PenSize,Angle,CS,SN,LX,LY,Blur,Padding,Fade,U,T,PX,PY,D,Alpha: Double;
  AX,AY,AxisLength,UnitX,UnitY,SideFactor,Center,Width,Along,Across,Len,Delta,Strength,Z,A,B,AcrossBound: Double;
  Tip,Back: TPointF; X,Y,X0,X1,Y0,Y1,RowX0,RowX1: Integer;
  FlatFeather: Boolean;
begin
  Result:=TRect.Empty;
  TipHeight:=SafeNumber(S.LiftHeight,16,0,80)*Lift;
  Len:=PenLength(S.Pen); PenSize:=PenModelScale(S,Len);
  Scale:=Max(1E-6,PenSize*GlobalScale);
  Angle:=(SafeNumber(S.PenAngle,35,-180,180)-90)*Pi/180; CS:=Cos(Angle); SN:=Sin(Angle);
  if S.Hand=whLeft then CS:=-CS;
  LX:=SafeNumber(S.LightX,-100,-400,400)/200; LY:=SafeNumber(S.LightY,-100,-400,400)/200;
  Tip:=PointF(GroundTip.X-LX*TipHeight*GlobalScale,GroundTip.Y-LY*TipHeight*GlobalScale);
  AX:=Len*Scale*(CS-AW_PEN_SHAFT_RISE*LX); AY:=Len*Scale*(SN+AW_PEN_SHAFT_RISE*(1-LY));
  Back:=PointF(Tip.X+AX,Tip.Y+AY); AxisLength:=Hypot(AX,AY);
  UnitX:=1; UnitY:=0; if AxisLength>1E-6 then begin UnitX:=AX/AxisLength; UnitY:=AY/AxisLength end;
  SideFactor:=UnitX*CS+UnitY*SN;
  if S.Hand=whLeft then SideFactor:=-SideFactor;
  AcrossBound:=PenMaxWidth(S.Pen)*Scale*Abs(SideFactor);
  Blur:=Max(0.25,(0.35+(TipHeight+Len*PenSize*AW_PEN_SHAFT_RISE)*0.05)*GlobalScale);
  Padding:=PenMaxWidth(S.Pen)*Scale+Blur*3.5;
  X0:=Max(0,Floor(Min(Tip.X,Back.X)-Padding)); X1:=Min(W-1,Ceil(Max(Tip.X,Back.X)+Padding));
  Y0:=Max(0,Floor(Min(Tip.Y,Back.Y)-Padding)); Y1:=Min(H-1,Ceil(Max(Tip.Y,Back.Y)+Padding));
  if (X0>X1) or (Y0>Y1) then Exit;
  Result:=Rect(X0,Y0,X1+1,Y1+1);
  for Y:=Y0 to Y1 do
  begin
    PY:=Y+0.5-Tip.Y;
    RowX0:=X0; RowX1:=X1;
    // 軸を包む帯の外側は、どの断面のぼかしも届かない。
    if (AxisLength>1E-6) and (Abs(UnitY)>1E-9) then
    begin
      A:=Tip.X-0.5+(PY*UnitX-Padding)/UnitY;
      B:=Tip.X-0.5+(PY*UnitX+Padding)/UnitY;
      RowX0:=Max(X0,Floor(EnsureRange(Min(A,B),X0-1.0,X1+1.0)));
      RowX1:=Min(X1,Ceil(EnsureRange(Max(A,B),X0-1.0,X1+1.0)));
    end;
    {$IFDEF AW_PROFILE}Inc(RenderProfile.ShadowPixels,Max(0,RowX1-RowX0+1));{$ENDIF}
    for X:=RowX0 to RowX1 do
    begin
      PX:=X+0.5-Tip.X;
      Along:=PX*UnitX+PY*UnitY;
      T:=1; if AxisLength>1E-6 then T:=EnsureRange(Along/AxisLength,0.0,1.0);
      U:=T*Len; Height:=TipHeight+U*PenSize*AW_PEN_SHAFT_RISE;
      Blur:=Max(0.25,(0.35+Height*0.05)*GlobalScale);
      Across:=-PX*UnitY+PY*UnitX;
      if (AxisLength>1E-6) and (Abs(Across)>AcrossBound+Blur*3.5) then Continue;
      PenCrossSection(S.Pen,U,Center,Width);
      Across:=Abs(Across-Center*Scale*SideFactor);
      Width:=Width*Scale*Abs(SideFactor);
      if AxisLength<=1E-6 then Width:=PenMaxWidth(S.Pen)*Scale;
      Delta:=Along-T*AxisLength;
      FlatFeather:=(S.Pen=pkQuill) and (Along>=0) and (Along<=AxisLength);
      if FlatFeather then D:=Across-Width else D:=Sqrt(Sqr(Delta)+Sqr(Across))-Width;
      if D>Blur*3.5 then Continue;
      Fade:=Min(1.0,Height/3); Fade:=Fade*Fade*(3-2*Fade);
      Strength:=0.28*Fade*Opacity/(1+Height*0.012);
      Z:=EnsureRange(D*1.6/Blur,-40.0,40.0);
      Alpha:=Strength*255*ShadowFalloff(Z);
      // 線形補間の誤差で8bit丸めが変わり得るときだけ、従来の式で求め直す。
      if Abs(Frac(Alpha)-0.5)<0.001 then
      begin
        if not FlatFeather then D:=Hypot(Delta,Across)-Width;
        Alpha:=Strength/(1+Exp(EnsureRange(D*1.6/Blur,-40.0,40.0)))*255;
      end;
      Blend(Output[Y*W+X],$000000,Round(Alpha));
    end;
  end;
end;

procedure ClearReducedLayer(var Pixels: TWritingPixels; W,H,Factor: Integer; out SW,SH: Integer);
begin
  SW:=(W+Factor-1) div Factor+2; SH:=(H+Factor-1) div Factor+2;
  SetLength(Pixels,SW*SH);
  FillChar(Pixels[0],SW*SH*SizeOf(TPIXEL_RGBA),0);
end;

procedure CompositeReducedLayer(var Output: TWritingPixels; const Pixels: TWritingPixels;
  W,H,SW,Shift: Integer; const Bounds: TRect; Colored: Boolean);
var Factor,WeightShift,Weight,Mask,Half: Integer;
  X,Y,SX,SY,FX,FY,At,Dest,Upper,Lower,Alpha,Total,WA,WB,WC,WD,R,G,B: Integer;
  A,Below,Right,Diagonal: TPIXEL_RGBA;
  Color: Cardinal;
begin
  if Bounds.IsEmpty then Exit;
  Factor:=1 shl Shift;
  WeightShift:=Shift+1; Weight:=1 shl WeightShift; Mask:=Weight-1; Half:=Weight*Weight div 2;
  for Y:=Max(0,(Bounds.Top-2)*Factor) to Min(H,Bounds.Bottom*Factor)-1 do
  begin
    SY:=2*Y+Factor+1; FY:=SY and Mask; SY:=SY shr WeightShift;
    Dest:=Y*W+Max(0,(Bounds.Left-2)*Factor);
    for X:=Max(0,(Bounds.Left-2)*Factor) to Min(W,Bounds.Right*Factor)-1 do
    begin
      SX:=2*X+Factor+1; FX:=SX and Mask; SX:=SX shr WeightShift;
      At:=SY*SW+SX;
      A:=Pixels[At]; Right:=Pixels[At+1]; Below:=Pixels[At+SW]; Diagonal:=Pixels[At+SW+1];
      Upper:=A.A*(Weight-FX)+Right.A*FX;
      Lower:=Below.A*(Weight-FX)+Diagonal.A*FX;
      Total:=Upper*(Weight-FY)+Lower*FY;
      Alpha:=(Total+Half) shr (2*WeightShift);
      if Alpha>0 then
      begin
        Color:=0;
        if Colored then
        begin
          // 透明側のRGBは補間に混ぜず、輪郭に黒い縁が出ないようにする。
          WA:=A.A*(Weight-FX)*(Weight-FY); WB:=Right.A*FX*(Weight-FY);
          WC:=Below.A*(Weight-FX)*FY; WD:=Diagonal.A*FX*FY;
          R:=(A.R*WA+Right.R*WB+Below.R*WC+Diagonal.R*WD+Total div 2) div Total;
          G:=(A.G*WA+Right.G*WB+Below.G*WC+Diagonal.G*WD+Total div 2) div Total;
          B:=(A.B*WA+Right.B*WB+Below.B*WC+Diagonal.B*WD+Total div 2) div Total;
          Color:=(Cardinal(R) shl 16) or (Cardinal(G) shl 8) or Cardinal(B);
        end;
        Blend(Output[Dest],Color,Alpha);
      end;
      Inc(Dest);
    end;
  end;
end;

procedure DrawWritingShadow(var Output,Layer: TWritingPixels; W,H: Integer; const Tip: TPointF;
  const S: TWritingSettings; GlobalScale,Opacity,Lift,LengthPx: Double);
var Bounds: TRect; Shift,Factor,SW,SH: Integer;
begin
  if LengthPx<1024 then
  begin
    DrawPenShadow(Output,W,H,Tip,S,GlobalScale,Opacity,Lift);
    Exit;
  end;
  // 大きな影はぼかしの幅も広い。影のアルファだけを低い解像度で求める。
  Shift:=1;
  if LengthPx>=1400 then Shift:=2;
  if LengthPx>=2800 then Shift:=3;
  Factor:=1 shl Shift;
  ClearReducedLayer(Layer,W,H,Factor,SW,SH);
  Bounds:=DrawPenShadow(Layer,SW,SH,PointF(Tip.X/Factor+1,Tip.Y/Factor+1),
    S,GlobalScale/Factor,Opacity,Lift);
  CompositeReducedLayer(Output,Layer,W,H,SW,Shift,Bounds,False);
end;

function DrawPen(var Output: TWritingPixels; W,H: Integer; const Tip: TPointF;
  const S: TWritingSettings; GlobalScale,Opacity,Lift: Double; Hand: TWritingHand): TRect;
var X,Y,X0,Y0,X1,Y1,SX,SY,Hits,BandBottom,Top,Bottom,PenX0,PenX1,OpaqueAlpha: Integer;
  Angle,CS,SN,Scale,Len,Radius,U,V,PX,PY,Padding,Grip,GripCenter,GripWidth,PenDepth,Side,LightX,LightY: Double;
  Color,SampleColor: Cardinal;
  RSum,GSum,BSum,RowX0,RowX1: Integer; Back: TPointF;
  Margin,BodyMargin,InvScale,DY,LowX,HighX,A,B: Double;
  HandBounds: TRect; Samples: PGripSamples; HandSample: TGripSample;
  ClipPen,SampleInstrument,UseBodyCenter: Boolean;
  Light: TPenLight;
  procedure PenRowBounds(Y: Integer; out Left,Right: Integer);
  begin
    Left:=W; Right:=-1;
    if (Y<Y0) or (Y>Y1) then Exit;
    if not ClipPen then begin Left:=X0; Right:=X1; Exit end;
    DY:=Y+0.5-Tip.Y; LowX:=X0+0.5-Tip.X; HighX:=X1+0.5-Tip.X;
    if Abs(CS)>1E-9 then
    begin
      A:=(-Margin-DY*SN)/CS; B:=(Len*Scale+Margin-DY*SN)/CS;
      LowX:=Max(LowX,Min(A,B)); HighX:=Min(HighX,Max(A,B));
    end else if (DY*SN< -Margin) or (DY*SN>Len*Scale+Margin) then Exit;
    if Abs(SN)>1E-9 then
    begin
      A:=(-Padding-DY*CS)/(-SN); B:=(Padding-DY*CS)/(-SN);
      LowX:=Max(LowX,Min(A,B)); HighX:=Min(HighX,Max(A,B));
    end else if Abs(DY*CS)>Padding then Exit;
    if LowX>HighX then Exit;
    Left:=Max(X0,Floor(LowX+Tip.X-0.5)); Right:=Min(X1,Ceil(HighX+Tip.X-0.5));
  end;
begin
  Angle:=(SafeNumber(S.PenAngle,35,-180,180)-90)*Pi/180; CS:=Cos(Angle); SN:=Sin(Angle);
  Len:=PenLength(S.Pen); Scale:=Max(1E-6,PenModelScale(S,Len)*GlobalScale); Radius:=Len*Scale+3;
  LightX:=SafeNumber(S.LightX,-100,-400,400); LightY:=SafeNumber(S.LightY,-100,-400,400);
  HandBounds:=Rect(0,0,0,0);
  Grip:=PenGripDistance(S.Pen);
  if Hand<>nil then
  begin
    PenCrossSection(S.Pen,Grip,GripCenter,GripWidth);
    Hand.Project(W,H,Tip,CS,SN,Scale,Grip,GripCenter,GripWidth,LightX,LightY,S.Hand=whLeft);
    HandBounds:=Hand.Bounds;
  end;
  Side:=1;
  if S.Hand=whLeft then begin CS:=-CS; Side:=-1 end;
  Light:=PenLight(LightX,LightY,CS,SN,Side);
  X0:=Max(0,Floor(Tip.X-Radius)); X1:=Min(W-1,Ceil(Tip.X+Radius));
  Y0:=Max(0,Floor(Tip.Y-Radius)); Y1:=Min(H-1,Ceil(Tip.Y+Radius));
  ClipPen:=True {$IFDEF AW_PROFILE}and not ProfileFullScan{$ENDIF};
  Margin:=0.25*(Abs(CS)+Abs(SN));
  UseBodyCenter:=(Scale>=8) and (Hand=nil) and (S.Pen<>pkQuill)
    {$IFDEF AW_PROFILE}and not ProfileFullScan{$ENDIF};
  InvScale:=1/Scale;
  BodyMargin:=Margin*InvScale;
  OpaqueAlpha:=Round(255*Opacity*(1-Lift*0.15));
  if ClipPen then begin
    Back:=PointF(Tip.X+Len*Scale*CS,Tip.Y+Len*Scale*SN); Padding:=PenMaxWidth(S.Pen)*Scale+1;
    X0:=Max(0,Floor(Min(Tip.X,Back.X)-Padding)); X1:=Min(W-1,Ceil(Max(Tip.X,Back.X)+Padding));
    Y0:=Max(0,Floor(Min(Tip.Y,Back.Y)-Padding)); Y1:=Min(H-1,Ceil(Max(Tip.Y,Back.Y)+Padding));
  end;
  Padding:=PenMaxWidth(S.Pen)*Scale+Margin;
  Top:=Y0; Bottom:=Y1;
  Result:=Rect(X0,Y0,X1+1,Y1+1);
  if not HandBounds.IsEmpty then
  begin
    Top:=Min(Top,HandBounds.Top); Bottom:=Max(Bottom,HandBounds.Bottom-1);
    UnionRect(Result,Result,HandBounds);
  end;
  BandBottom:=Top;
  for Y:=Top to Bottom do
  begin
    if (Hand<>nil) and (Y=BandBottom) then
    begin
      BandBottom:=Min(Bottom+1,(Y div AW_HAND_BAND_ROWS+1)*AW_HAND_BAND_ROWS);
      Hand.RasterBand(Y,BandBottom);
    end;
    PenRowBounds(Y,PenX0,PenX1);
    RowX0:=PenX0; RowX1:=PenX1;
    if (Y>=HandBounds.Top) and (Y<HandBounds.Bottom) then
    begin
      RowX0:=Min(RowX0,HandBounds.Left); RowX1:=Max(RowX1,HandBounds.Right-1);
    end;
    {$IFDEF AW_PROFILE}Inc(RenderProfile.PenPixels,Max(0,PenX1-PenX0+1));{$ENDIF}
    for X:=RowX0 to RowX1 do
    begin
      if UseBodyCenter then
      begin
        PX:=X+0.5-Tip.X; PY:=Y+0.5-Tip.Y;
        U:=(PX*CS+PY*SN)*InvScale; V:=(-PX*SN+PY*CS)*InvScale;
        if TrySamplePenBody(S.Pen,U,V*Side,BodyMargin,Len,Light,SampleColor) then
        begin
          Blend(Output[Y*W+X],SampleColor,OpaqueAlpha);
          Continue;
        end;
      end;
      SampleInstrument:=(X>=PenX0) and (X<=PenX1);
      Samples:=nil;
      if Hand<>nil then Samples:=Hand.SamplesAt(X,Y);
      if not SampleInstrument and (Samples=nil) then Continue;
      Hits:=0; RSum:=0; GSum:=0; BSum:=0;
      for SY:=0 to 1 do for SX:=0 to 1 do
      begin
        SampleColor:=0; U:=0; PenDepth:=0;
        // 手だけがある範囲ではペンの断面や材質を計算しない。
        if SampleInstrument then
        begin
          PX:=X+0.25+SX*0.5-Tip.X; PY:=Y+0.25+SY*0.5-Tip.Y;
          U:=(PX*CS+PY*SN)/Scale; V:=(-PX*SN+PY*CS)/Scale;
          SampleColor:=SamplePen(S.Pen,U,V*Side,Len,Light,PenDepth);
        end;
        if Samples<>nil then
        begin
          HandSample:=Samples^[SY*2+SX];
          // 軸の根元側ほど紙から高くなり、手前を通る。影と同じ傾きを使う。
          if (HandSample.Color<>0) and ((SampleColor=0) or (HandSample.Depth>PenDepth+(U-Grip)*AW_PEN_SHAFT_RISE)) then
            SampleColor:=HandSample.Color;
        end;
        if SampleColor=0 then Continue;
        Inc(Hits); Inc(RSum,(SampleColor shr 16) and 255);
        Inc(GSum,(SampleColor shr 8) and 255); Inc(BSum,SampleColor and 255);
      end;
      if Hits=0 then Continue;
      Color:=(Cardinal(RSum div Hits) shl 16) or (Cardinal(GSum div Hits) shl 8) or Cardinal(BSum div Hits);
      Blend(Output[Y*W+X],Color,Round(Hits*255*Opacity*(1-Lift*0.15)/4));
    end;
  end;
end;

procedure DrawWritingPen(var Output,Layer: TWritingPixels; W,H: Integer; const Tip: TPointF;
  const S: TWritingSettings; GlobalScale,Opacity,Lift,LengthPx: Double; Hand: TWritingHand);
var Bounds: TRect; Shift,Factor,SW,SH: Integer;
begin
  if (Hand=nil) or (LengthPx<1024) then
  begin
    DrawPen(Output,W,H,Tip,S,GlobalScale,Opacity,Lift,Hand);
    Exit;
  end;
  // 大きな手はペンと同じ縮小面で奥行きを比較してから、合成した輪郭を引き伸ばす。
  Shift:=1;
  if LengthPx>=1400 then Shift:=2;
  Factor:=1 shl Shift;
  ClearReducedLayer(Layer,W,H,Factor,SW,SH);
  Bounds:=DrawPen(Layer,SW,SH,PointF(Tip.X/Factor+1,Tip.Y/Factor+1),
    S,GlobalScale/Factor,Opacity,Lift,Hand);
  CompositeReducedLayer(Output,Layer,W,H,SW,Shift,Bounds,True);
end;

procedure TWritingRenderer.Render(const Input: TWritingPixels; Width,Height: Integer;
  Time: Double; const S: TWritingSettings; var Output: TWritingPixels);
var GlobalScale,OffsetX,OffsetY,Opacity,D,LocalD,Scale,PX,PY,FX,FY,Alpha,WX,WY: Double;
  PG: TPlacedGlyph; G: TWritingGlyph; X,Y,X0,Y0,X1,Y1,IX,IY,SX,SY,MX,MY,Index: Integer;
  Complete: Boolean; Pen: TPointF; Lift,Len,LengthPx: Double;
  {$IFDEF AW_PROFILE}Stamp: Int64;{$ENDIF}
begin
  if (Width<=0) or (Height<=0) or (Width>8192) or (Height>8192) or
    (Int64(Width)*Height>AW_MAX_PIXELS) then raise EArgumentException.Create('Invalid output dimensions');
  {$IFDEF AW_PROFILE}Inc(RenderProfile.Frames); Stamp:=TStopwatch.GetTimeStamp;{$ENDIF}
  Prepare(S);
  {$IFDEF AW_PROFILE}Inc(RenderProfile.LayoutTicks,TStopwatch.GetTimeStamp-Stamp); Stamp:=TStopwatch.GetTimeStamp;{$ENDIF}
  SetLength(Output,Width*Height);
  if Length(Input)=Length(Output) then Move(Input[0],Output[0],Length(Output)*SizeOf(TPIXEL_RGBA))
  else FillChar(Output[0],Length(Output)*SizeOf(TPIXEL_RGBA),0);
  {$IFDEF AW_PROFILE}Inc(RenderProfile.ClearTicks,TStopwatch.GetTimeStamp-Stamp);{$ENDIF}
  GlobalScale:=SafeNumber(S.Scale,100,0,1000)/100;
  Opacity:=1-SafeNumber(S.Transparency,0,0,100)/100;
  if (GlobalScale<=0) or (Opacity<=0) then Exit;
  D:=DistanceAtTime(Time,S);
  OffsetX:=Width/2+S.X-(FBounds.Left+FBounds.Right)/2*GlobalScale;
  OffsetY:=Height/2+S.Y-(FBounds.Top+FBounds.Bottom)/2*GlobalScale;
  {$IFDEF AW_PROFILE}Stamp:=TStopwatch.GetTimeStamp;{$ENDIF}
  for PG in FGlyphs do
  begin
    G:=PG.Glyph; if (Length(G.Mask)=0) or (D<=PG.StartDistance) then Continue;
    Complete:=D>=PG.EndDistance; LocalD:=(D-PG.StartDistance)/PG.Scale;
    Scale:=PG.Scale*GlobalScale; PX:=OffsetX+PG.X*GlobalScale; PY:=OffsetY+PG.Y*GlobalScale;
    X0:=Max(0,Floor(PX-1)); Y0:=Max(0,Floor(PY-1));
    X1:=Min(Width-1,Ceil(PX+G.Width*Scale+1)); Y1:=Min(Height-1,Ceil(PY+G.Height*Scale+1));
    for Y:=Y0 to Y1 do for X:=X0 to X1 do
    begin
      FX:=(X+0.5-PX)/Scale-0.5; FY:=(Y+0.5-PY)/Scale-0.5;
      IX:=Floor(FX); IY:=Floor(FY); FX:=FX-IX; FY:=FY-IY; Alpha:=0;
      for SY:=0 to 1 do for SX:=0 to 1 do
      begin
        MX:=IX+SX; MY:=IY+SY;
        if (MX<0) or (MY<0) or (MX>=G.Width) or (MY>=G.Height) then Continue;
        Index:=MY*G.Width+MX;
        if not Complete and (G.Reveal[Index]>LocalD) then Continue;
        if SX=0 then WX:=1-FX else WX:=FX;
        if SY=0 then WY:=1-FY else WY:=FY;
        Alpha:=Alpha+G.Mask[Index]*WX*WY;
      end;
      if Alpha>0 then Blend(Output[Y*Width+X],S.InkColor,Round(Alpha*Opacity));
    end;
  end;
  {$IFDEF AW_PROFILE}Inc(RenderProfile.InkTicks,TStopwatch.GetTimeStamp-Stamp);{$ENDIF}
  if S.ShowPen and (S.Pen<>pkNone) and PenAt(D,Pen,Lift) then
  begin
    Pen:=PointF(OffsetX+Pen.X*GlobalScale,OffsetY+Pen.Y*GlobalScale);
    Len:=PenLength(S.Pen); LengthPx:=Len*PenModelScale(S,Len)*GlobalScale;
    {$IFDEF AW_PROFILE}Stamp:=TStopwatch.GetTimeStamp;{$ENDIF}
    DrawWritingShadow(Output,FPenLayer,Width,Height,Pen,S,GlobalScale,Opacity,Lift,LengthPx);
    {$IFDEF AW_PROFILE}Inc(RenderProfile.ShadowTicks,TStopwatch.GetTimeStamp-Stamp);{$ENDIF}
    Pen.Y:=Pen.Y-SafeNumber(S.LiftHeight,16,0,80)*Lift*GlobalScale;
    {$IFDEF AW_PROFILE}Stamp:=TStopwatch.GetTimeStamp;{$ENDIF}
    if S.Hand=whHidden then DrawPen(Output,Width,Height,Pen,S,GlobalScale,Opacity,Lift,nil)
    else
    begin
      if FHand=nil then FHand:=TWritingHand.Create;
      DrawWritingPen(Output,FPenLayer,Width,Height,Pen,S,GlobalScale,Opacity,Lift,LengthPx,FHand);
    end;
    {$IFDEF AW_PROFILE}Inc(RenderProfile.PenTicks,TStopwatch.GetTimeStamp-Stamp);{$ENDIF}
  end;
end;

procedure InitializeShadowResponse;
var I: Integer;
begin
  for I:=0 to High(ShadowResponse) do ShadowResponse[I]:=1/(1+Exp(I/ShadowStepsPerUnit-40));
end;

initialization
  InitializeShadowResponse;
end.

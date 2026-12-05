unit AutoWriting_Hand;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// SYNC_Handの握り姿勢を投影し、筆記具と共有する画素サンプルの色・深度を求める。

interface

uses System.Types, Hand_Mesh;

const
  AW_HAND_BAND_ROWS = 64;

type
  TGripSample = record
    Depth: Single; // ペン軸を0とし、カメラ側が正。単位は拡大前のペンのピクセル。
    Color: Cardinal; // RGB。0は未描画。
  end;
  TGripSamples = array[0..3] of TGripSample;
  PGripSamples = ^TGripSamples;

  TWritingHand = class
  private type
    TProjectedVertex = record
      X,Y,Depth: Single;
      Color: TVec3;
    end;
    TRasterFace = record
      Triangle: THandTriangle;
      Bounds: TRect;
    end;
  private
    FVertices: TArray<TProjectedVertex>;
    FTriangles: TArray<THandTriangle>;
    FBounds, FBand: TRect;
    FSamples: TArray<TGripSamples>;
    FFaces: TArray<TRasterFace>;
    FBandOffsets, FBandFaces: TArray<Integer>;
    FLightX, FLightY: Double;
    FLeftHand: Boolean;
    procedure IndexVisibleFaces;
    procedure RasterTriangle(const A,B,C: TProjectedVertex; const Bounds: TRect);
  public
    // Tipは持ち上げ後のペン先。AxisX/Yは鏡映前のペン軸の単位ベクトル。
    // 投影と作業バッファはこのインスタンスが所有する。モデルは全インスタンスで読取専用に共有する。
    procedure Project(W,H: Integer; const Tip: TPointF; AxisX,AxisY,PenScale,GripAlong,
      GripAcross,GripRadius,LightX,LightY: Double; LeftHand: Boolean);
    procedure RasterBand(Top,Bottom: Integer);
    // 現在の帯を借用する。次のRasterBand以降は無効。範囲外はnil。
    function SamplesAt(X,Y: Integer): PGripSamples; inline;
    property Bounds: TRect read FBounds;
  end;

implementation

uses System.Math, System.SyncObjs, Hand_Model, Hand_Pose;

const
  // 親指と人差し指で軸を支え、中指を下に回す。薬指と小指は掌側に曲げる。
  LeftGripDirections: THandGripDirections = (
    ((X:-0.410;Y:-0.879;Z:0.244), (X:-0.162;Y:-0.984;Z:0.080), (X:0.059;Y:-0.970;Z:0.237)),
    ((X:-0.365;Y:-0.923;Z:0.122), (X:0.191;Y:-0.480;Z:0.857), (X:-0.794;Y:0.523;Z:0.311)),
    ((X:-0.261;Y:-0.641;Z:0.722), (X:-0.829;Y:0.056;Z:0.557), (X:-0.678;Y:0.735;Z:0.013)),
    ((X:-0.04;Y:-0.44;Z:0.90), (X:-0.08;Y:0.68;Z:0.72), (X:-0.15;Y:0.90;Z:-0.41)),
    ((X:-0.08;Y:-0.35;Z:0.94), (X:-0.13;Y:0.75;Z:0.65), (X:-0.22;Y:0.86;Z:-0.46)));
  // 右手の4指はこぶしの手前まで曲げ、薬指と小指は軸から離す。
  RightGripDirections: THandGripDirections = (
    ((X:-0.461;Y:-0.801;Z:0.382), (X:-0.346;Y:-0.938;Z:0.030), (X:0.390;Y:-0.903;Z:0.178)),
    ((X:-0.140;Y:-0.700;Z:0.700), (X:-0.140;Y:0.371;Z:0.918), (X:-0.110;Y:0.951;Z:0.291)),
    ((X:-0.340;Y:-0.526;Z:0.780), (X:-0.290;Y:0.563;Z:0.774), (X:-0.300;Y:0.952;Z:-0.067)),
    ((X:-0.045;Y:-0.292;Z:0.955), (X:-0.060;Y:0.873;Z:0.484), (X:-0.080;Y:0.796;Z:-0.600)),
    ((X:-0.090;Y:-0.207;Z:0.974), (X:-0.110;Y:0.869;Z:0.482), (X:-0.130;Y:0.832;Z:-0.540)));
  LeftGripCenter: TVec3 = (X:-57;Y:-48;Z:46);
  RightGripCenter: TVec3 = (X:-51;Y:-40;Z:49);
  MeshScale = 0.42; // SYNC_Handのモデル座標をペンの座標へ換算

var
  ModelLock: TCriticalSection;
  GripMeshes: array[Boolean] of THandMesh;

function WritingGrip(LeftHand: Boolean): THandMesh;
var Model: THandModel;
  Posed: TPosedHand;
  Horizontal,Vertical,ViewRight,ViewDown,ViewFront,Position,Normal: TVec3;
  Center: TVec3;
  ArmAngle,ArmSin,ArmCos: Single;
  Mesh: ^THandMesh;
  I: Integer;
begin
  ModelLock.Acquire;
  try
    Mesh:=@GripMeshes[LeftHand];
    if Mesh^.Vertices=nil then
    begin
      Model:=BuildHandModel;
      Model.SetArmLength(12);
      // 手の甲はモデルのZ負側。右手は薬指・小指を曲げた握りを斜め上から見下ろす。
      if LeftHand then
      begin
        Posed:=BuildHandGrip(Model,LeftGripDirections);
        Center:=LeftGripCenter;
        ViewFront:=Normalize(Vec(-0.14,-0.24,-1));
        ArmAngle:=-42*Pi/180;
      end
      else
      begin
        Posed:=BuildHandGrip(Model,RightGripDirections);
        Center:=RightGripCenter;
        ViewFront:=Normalize(Vec(0,-0.38,-0.92));
        ArmAngle:=-49*Pi/180;
      end;
      Horizontal:=Normalize(Subtract(Vec(1,0,0),Scale(ViewFront,ViewFront.X)));
      Vertical:=Cross(Horizontal,ViewFront);
      SinCos(ArmAngle,ArmSin,ArmCos);
      ViewRight:=Subtract(Scale(Horizontal,ArmCos),Scale(Vertical,ArmSin));
      ViewDown:=Add(Scale(Horizontal,ArmSin),Scale(Vertical,ArmCos));
      for I:=0 to High(Posed.Skin.Vertices) do
      begin
        Position:=Subtract(Posed.Skin.Vertices[I].Position,Center);
        Normal:=Posed.Skin.Vertices[I].Normal;
        Posed.Skin.Vertices[I].Position:=Scale(Vec(Dot(Position,ViewRight),Dot(Position,ViewDown),Dot(Position,ViewFront)),MeshScale);
        Posed.Skin.Vertices[I].Normal:=Vec(Dot(Normal,ViewRight),Dot(Normal,ViewDown),Dot(Normal,ViewFront));
      end;
      Mesh^:=Posed.Skin;
    end;
    Result:=Mesh^;
  finally
    ModelLock.Release;
  end;
end;

function SkinColor(const V: THandVertex; const Key: TVec3): TVec3;
var Skin, Nail: TVec3;
  Light, Palm: Single;
begin
  Skin:=Vec(237,184,159);
  Palm:=V.PalmTone;
  Skin:=Add(Skin,Scale(Subtract(Vec(255,255,255),Skin),0.07*Palm));
  Nail:=Add(Scale(Skin,0.73),Vec(68,62,61));
  Nail:=Add(Scale(Nail,1-0.23*V.NailTip),Scale(Vec(253,245,238),0.23*V.NailTip));
  Skin:=Add(Scale(Skin,1-V.Nail),Scale(Nail,V.Nail));
  Skin:=Add(Scale(Skin,1-V.PalmCrease),Scale(Vec(182,135,119),V.PalmCrease));
  Light:=0.65+0.32*Max(0,Dot(V.Normal,Key))+0.11*Max(0,V.Normal.Z);
  Result:=Scale(Skin,Min(1.0,Light)*(1-0.22*V.Crease));
end;

procedure TWritingHand.Project(W,H: Integer; const Tip: TPointF; AxisX,AxisY,PenScale,GripAlong,
  GripAcross,GripRadius,LightX,LightY: Double; LeftHand: Boolean);
var Mesh: THandMesh;
  V: THandVertex;
  I: Integer;
  Mirror,AnchorX,AnchorY,L,R,T,B: Double;
  Key: TVec3;
  UpdateColors: Boolean;
begin
  Mesh:=WritingGrip(LeftHand);
  FTriangles:=Mesh.Triangles;
  UpdateColors:=(Length(FVertices)<>Length(Mesh.Vertices)) or (FLeftHand<>LeftHand) or
    (FLightX<>LightX) or (FLightY<>LightY);
  SetLength(FVertices,Length(Mesh.Vertices));
  Mirror:=1;
  if LeftHand then Mirror:=-1;
  // 握る位置はペン軸に追従させ、手首と前腕の向きは画面の手前側に保つ。
  AnchorX:=Tip.X+Mirror*(GripAlong*AxisX-GripAcross*AxisY)*PenScale;
  AnchorY:=Tip.Y+(GripAlong*AxisY+GripAcross*AxisX)*PenScale;
  if UpdateColors then Key:=Normalize(Vec(Mirror*LightX,LightY,200));
  L:=W; T:=H; R:=0; B:=0;
  for I:=0 to High(FVertices) do
  begin
    V:=Mesh.Vertices[I];
    FVertices[I].X:=AnchorX+Mirror*V.Position.X*PenScale;
    FVertices[I].Y:=AnchorY+V.Position.Y*PenScale;
    FVertices[I].Depth:=V.Position.Z+GripRadius;
    if UpdateColors then FVertices[I].Color:=SkinColor(V,Key);
    L:=Min(L,FVertices[I].X); R:=Max(R,FVertices[I].X);
    T:=Min(T,FVertices[I].Y); B:=Max(B,FVertices[I].Y);
  end;
  FBounds:=Rect(EnsureRange(Floor(L),0,W),EnsureRange(Floor(T),0,H),
    EnsureRange(Ceil(R),0,W),EnsureRange(Ceil(B),0,H));
  FLightX:=LightX; FLightY:=LightY; FLeftHand:=LeftHand;
  if not FBounds.IsEmpty then IndexVisibleFaces;
end;

procedure TWritingHand.IndexVisibleFaces;
var Triangle: THandTriangle; A,B,C: ^TProjectedVertex; Bounds: TRect;
  L,T,R,Bottom: Single; FaceCount,BandCount,Face,Band: Integer;
  Cursor: TArray<Integer>;
begin
  BandCount:=(FBounds.Bottom+AW_HAND_BAND_ROWS-1) div AW_HAND_BAND_ROWS;
  SetLength(FBandOffsets,BandCount+1);
  FillChar(FBandOffsets[0],Length(FBandOffsets)*SizeOf(Integer),0);
  if Length(FFaces)<Length(FTriangles) then SetLength(FFaces,Length(FTriangles));
  FaceCount:=0;
  for Triangle in FTriangles do
  begin
    A:=@FVertices[Triangle[0]]; B:=@FVertices[Triangle[1]]; C:=@FVertices[Triangle[2]];
    L:=Min(A^.X,Min(B^.X,C^.X)); R:=Max(A^.X,Max(B^.X,C^.X));
    T:=Min(A^.Y,Min(B^.Y,C^.Y)); Bottom:=Max(A^.Y,Max(B^.Y,C^.Y));
    if (R<FBounds.Left) or (L>=FBounds.Right) or (Bottom<FBounds.Top) or (T>=FBounds.Bottom) then Continue;
    Bounds:=Rect(Trunc(Max(L,FBounds.Left)),Trunc(Max(T,FBounds.Top)),
      Trunc(Min(R,FBounds.Right-1))+1,Trunc(Min(Bottom,FBounds.Bottom-1))+1);
    FFaces[FaceCount].Triangle:=Triangle; FFaces[FaceCount].Bounds:=Bounds; Inc(FaceCount);
    for Band:=Bounds.Top div AW_HAND_BAND_ROWS to (Bounds.Bottom-1) div AW_HAND_BAND_ROWS do
      Inc(FBandOffsets[Band+1]);
  end;
  for Band:=1 to BandCount do Inc(FBandOffsets[Band],FBandOffsets[Band-1]);
  if Length(FBandFaces)<FBandOffsets[BandCount] then SetLength(FBandFaces,FBandOffsets[BandCount]);
  Cursor:=Copy(FBandOffsets,0,BandCount);
  // 奥行きが等しいサンプルでは先に処理した面を採用するため、元のメッシュ順を保つ。
  for Face:=0 to FaceCount-1 do
  begin
    Bounds:=FFaces[Face].Bounds;
    for Band:=Bounds.Top div AW_HAND_BAND_ROWS to (Bounds.Bottom-1) div AW_HAND_BAND_ROWS do
    begin
      FBandFaces[Cursor[Band]]:=Face; Inc(Cursor[Band]);
    end;
  end;
end;

procedure TWritingHand.RasterTriangle(const A,B,C: TProjectedVertex; const Bounds: TRect);
var U,V: TPointF;
  Area,InvArea,WA,WB,WC,Depth: Single;
  DX,DY: array[0..1] of Single;
  Color: TVec3;
  X,Y,X0,X1,Y0,Y1,SX,SY: Integer;
  Samples: PGripSamples;
  Sample: ^TGripSample;
begin
  U:=PointF(B.X-A.X,B.Y-A.Y); V:=PointF(C.X-A.X,C.Y-A.Y);
  Area:=U.X*V.Y-U.Y*V.X;
  if Abs(Area)<1E-7 then Exit;
  Y0:=Max(FBand.Top,Bounds.Top); Y1:=Min(FBand.Bottom,Bounds.Bottom)-1;
  X0:=Bounds.Left; X1:=Bounds.Right-1;
  InvArea:=1/Area;
  for Y:=Y0 to Y1 do
  begin
    Samples:=@FSamples[(Y-FBand.Top)*FBand.Width+X0-FBand.Left];
    DY[0]:=Y+0.25-A.Y; DY[1]:=Y+0.75-A.Y;
    for X:=X0 to X1 do
    begin
      DX[0]:=X+0.25-A.X; DX[1]:=X+0.75-A.X;
      for SY:=0 to 1 do for SX:=0 to 1 do
      begin
        WB:=(DX[SX]*V.Y-DY[SY]*V.X)*InvArea;
        WC:=(U.X*DY[SY]-U.Y*DX[SX])*InvArea;
        if (WB<0) or (WC<0) or (WB+WC>1) then Continue;
        Depth:=A.Depth+WB*(B.Depth-A.Depth)+WC*(C.Depth-A.Depth);
        Sample:=@Samples^[SY*2+SX];
        if (Sample^.Color<>0) and (Depth<=Sample^.Depth) then Continue;
        WA:=1-WB-WC;
        Color.X:=A.Color.X*WA+(B.Color.X*WB+C.Color.X*WC);
        Color.Y:=A.Color.Y*WA+(B.Color.Y*WB+C.Color.Y*WC);
        Color.Z:=A.Color.Z*WA+(B.Color.Z*WB+C.Color.Z*WC);
        Sample^.Depth:=Depth;
        Sample^.Color:=(Cardinal(Round(Color.X)) shl 16) or
          (Cardinal(Round(Color.Y)) shl 8) or Cardinal(Round(Color.Z));
      end;
      Inc(Samples);
    end;
  end;
end;

procedure TWritingHand.RasterBand(Top,Bottom: Integer);
var Face: ^TRasterFace;
  I,Band,Count: Integer;
begin
  FBand:=FBounds;
  FBand.Top:=Max(FBand.Top,Top);
  FBand.Bottom:=Min(FBand.Bottom,Bottom);
  if FBand.IsEmpty then Exit;
  Count:=FBand.Width*FBand.Height;
  if Length(FSamples)<Count then SetLength(FSamples,Count);
  FillChar(FSamples[0],Count*SizeOf(TGripSamples),0);
  Band:=FBand.Top div AW_HAND_BAND_ROWS;
  for I:=FBandOffsets[Band] to FBandOffsets[Band+1]-1 do
  begin
    Face:=@FFaces[FBandFaces[I]];
    RasterTriangle(FVertices[Face^.Triangle[0]],FVertices[Face^.Triangle[1]],
      FVertices[Face^.Triangle[2]],Face^.Bounds);
  end;
end;

function TWritingHand.SamplesAt(X,Y: Integer): PGripSamples;
begin
  Result:=nil;
  if (X>=FBand.Left) and (X<FBand.Right) and (Y>=FBand.Top) and (Y<FBand.Bottom) then
    Result:=@FSamples[(Y-FBand.Top)*FBand.Width+X-FBand.Left];
end;

initialization
  ModelLock:=TCriticalSection.Create;
finalization
  ModelLock.Free;
end.

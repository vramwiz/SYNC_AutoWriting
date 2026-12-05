unit AutoWriting_LayoutTests;

// Copyright (c) 2026 VRAMの魔術師 / SPDX-License-Identifier: GPL-3.0-only
// 検査EXE自身が開いたフォームだけを操作する。HWNDとCheckは呼出中だけ借用する。
interface

uses Winapi.Windows, AutoWriting_PenTests;

procedure CheckWritingSettingsLayout(Form: HWND; Check: TPenCheck);

implementation

uses System.SysUtils, System.Types, Winapi.Messages, Winapi.CommCtrl;

type
  PControls = ^TControls;
  TControls = record
    FontBox,Scroll,Size,PenSize,Speed,MoveSpeed,Angle,Lift,LightX,LightY,Bold,Italic,PenBox,HandBox,Colour: HWND;
    CheckCount,SliderCount: Integer;
  end;

function FindControl(Wnd: HWND; Param: LPARAM): BOOL; stdcall;
var ClassName,Text: array[0..127] of Char; C: PControls;
begin
  Result:=True;
  try
    C:=PControls(Param); GetClassName(Wnd,ClassName,Length(ClassName)); GetWindowText(Wnd,Text,Length(Text));
    if string(ClassName)='TScrollBox' then C.Scroll:=Wnd;
    if (string(ClassName)='TComboBox') and (SendMessage(Wnd,CB_GETCOUNT,0,0)>6) then C.FontBox:=Wnd;
    if (string(ClassName)='TComboBox') and (SendMessage(Wnd,CB_GETCOUNT,0,0)=6) then C.PenBox:=Wnd;
    if (string(ClassName)='TComboBox') and (SendMessage(Wnd,CB_GETCOUNT,0,0)=3) then C.HandBox:=Wnd;
    if (string(ClassName)='TButton') and (string(Text)='文字色を選択') then C.Colour:=Wnd;
    if string(ClassName)='TWritingValueSlider' then
    begin
      Inc(C.SliderCount);
      if string(Text)='基準サイズ' then C.Size:=Wnd;
      if string(Text)='ペン（px）' then C.PenSize:=Wnd;
      if string(Text)='ペン速度（px / 秒）' then C.Speed:=Wnd;
      if string(Text)='ペンの移動速度（px / 秒）' then C.MoveSpeed:=Wnd;
      if string(Text)='角度（°）' then C.Angle:=Wnd;
      if string(Text)='持上げ高さ' then C.Lift:=Wnd;
      if string(Text)='光源X' then C.LightX:=Wnd;
      if string(Text)='光源Y' then C.LightY:=Wnd;
    end;
    if string(ClassName)='TCheckBox' then
    begin Inc(C.CheckCount); if string(Text)='太字' then C.Bold:=Wnd; if string(Text)='斜体' then C.Italic:=Wnd end;
  except Result:=False end;
end;

procedure CheckWritingSettingsLayout(Form: HWND; Check: TPenCheck);
var C: TControls; R,A,B: TRect; P: TPoint; Before,After: TScrollInfo;
  Index: Integer; Position: LPARAM;
  procedure SameRow(LeftControl,RightControl: HWND; const Name: string);
  begin
    Check((LeftControl<>0) and (RightControl<>0),Name+' controls exist');
    GetWindowRect(LeftControl,A); GetWindowRect(RightControl,B);
    Check((Abs(A.Top-B.Top)<=1) and (A.Right<B.Left),Name+' are side by side');
  end;
begin
  FillChar(C,SizeOf(C),0); EnumChildWindows(Form,@FindControl,LPARAM(@C));
  Check((C.FontBox<>0) and (C.Scroll<>0) and (C.Size<>0),'Font combo and settings scroll found');
  Check(C.CheckCount=2,'Only bold and italic checkboxes remain');
  Check(C.SliderCount=14,'All 14 dedicated numerical settings use horizontal sliders');
  Check((C.PenBox<>0) and (C.HandBox<>0) and (C.Colour<>0),'Pen, hand and ink colour controls found');
  Check((C.Speed<>0) and (C.MoveSpeed<>0),'Both speed controls are visible');
  GetWindowRect(C.Speed,A); GetWindowRect(C.MoveSpeed,B);
  Check((A.Left=B.Left) and (A.Bottom<=B.Top),'Movement speed has its own row below writing speed');
  GetWindowRect(C.PenBox,A);
  Check(B.Bottom<=A.Top,'Movement speed does not overlap the pen selector');
  GetWindowRect(C.HandBox,B);
  Check((A.Left=B.Left) and (A.Right=B.Right) and (B.Top>=A.Bottom) and (B.Top-A.Bottom<A.Height),
    'Hand selector has an aligned row directly below the pen selector');
  A:=B; GetWindowRect(C.Colour,B);
  Check((B.Top>=A.Bottom) and (B.Top-A.Bottom<A.Height),'Colour control sits directly below the hand selector');
  Check((GetWindowLong(C.FontBox,GWL_STYLE) and $3)=CBS_DROPDOWNLIST,'Font selector is a list combo');
  Index:=SendMessage(C.FontBox,CB_FINDSTRINGEXACT,WPARAM(-1),LPARAM(PChar('ＭＳ ゴシック')));
  Check(Index>=0,'Font combo offers MS Gothic'); SendMessage(C.FontBox,CB_SETCURSEL,Index,0);
  SendMessage(GetParent(C.FontBox),WM_COMMAND,(GetDlgCtrlID(C.FontBox) and $FFFF) or (CBN_SELCHANGE shl 16),LPARAM(C.FontBox));
  Check((C.Bold<>0) and (C.Italic<>0),'Font styles remain available');
  SendMessage(C.Bold,BM_CLICK,0,0); SendMessage(C.Italic,BM_CLICK,0,0);
  SameRow(C.Size,C.PenSize,'Font and pen size'); SameRow(C.Angle,C.Lift,'Angle and lift'); SameRow(C.LightX,C.LightY,'Light XY');
  FillChar(Before,SizeOf(Before),0); Before.cbSize:=SizeOf(Before); Before.fMask:=SIF_ALL;
  Check(GetScrollInfo(C.Scroll,SB_VERT,Before),'Read settings scroll range');
  Check(Before.nMax>=Integer(Before.nPage),'Settings overflow is available for wheel test');
  GetWindowRect(Form,R); P:=Point(R.Right-80,R.Top+220);
  Position:=LPARAM((P.X and $FFFF) or ((P.Y and $FFFF) shl 16));
  SetFocus(C.Size); SendMessage(C.Size,WM_MOUSEWHEEL,WPARAM($FF880000),Position);
  After:=Before; GetScrollInfo(C.Scroll,SB_VERT,After);
  Check(After.nPos>Before.nPos,'Wheel scrolls over a focused parameter');
  Check(SendMessage(C.Size,TBM_GETPOS,0,0)=80,'Scrolling does not alter the focused slider');
  SendMessage(C.Size,WM_MOUSEWHEEL,WPARAM($00780000),Position);
  GetScrollInfo(C.Scroll,SB_VERT,After); Check(After.nPos=Before.nPos,'Wheel returns to original position');
end;

end.

unit HorizontalTrackBarRenderer;

interface

uses
  System.Types,
  Vcl.Graphics;

const
  HorizontalTrackBarBackground = TColor($00262626);
  HorizontalTrackBarChannel = TColor($00585858);
  HorizontalTrackBarAccent = TColor($009BCF9B);

type
  THorizontalTrackBarRenderState = record
    BackgroundColor: TColor;
    ChannelColor: TColor;
    ClientRect: TRect;
    DisabledColor: TColor;
    Enabled: Boolean;
    FillColor: TColor;
    Focused: Boolean;
    Frequency: Integer;
    Maximum: Integer;
    Minimum: Integer;
    PPI: Integer;
    ShowTicks: Boolean;
    ThumbBorderColor: TColor;
    ThumbColor: TColor;
    ThumbX: Integer;
    TickColor: TColor;
    TrackRect: TRect;
  end;

procedure DrawHorizontalTrackBar(Canvas: TCanvas;
  const State: THorizontalTrackBarRenderState);

implementation

uses
  System.Math,
  Winapi.Windows;

function Scale(Value, PPI: Integer): Integer;
begin
  Result := MulDiv(Value, PPI, 96);
end;

procedure DrawHorizontalTrackBar(Canvas: TCanvas;
  const State: THorizontalTrackBarRenderState);
var
  ActiveColor: TColor;
  ChannelRect, FocusRect, ThumbRect: TRect;
  ChannelY, LineHeight, FrequencyValue, Tick, TickX: Integer;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := State.BackgroundColor;
  Canvas.FillRect(State.ClientRect);
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  ChannelY := State.TrackRect.Top;
  LineHeight := Max(2, Scale(3, State.PPI));
  ChannelRect := Rect(State.TrackRect.Left, ChannelY - LineHeight div 2,
    State.TrackRect.Right, ChannelY + (LineHeight + 1) div 2);
  Canvas.Brush.Color := State.ChannelColor;
  Canvas.Pen.Color := State.ChannelColor;
  Canvas.RoundRect(ChannelRect, LineHeight, LineHeight);

  if State.Enabled then ActiveColor := State.FillColor
  else ActiveColor := State.DisabledColor;
  ChannelRect.Right := State.ThumbX;
  if not ChannelRect.IsEmpty then
  begin
    Canvas.Brush.Color := ActiveColor;
    Canvas.Pen.Color := ActiveColor;
    Canvas.RoundRect(ChannelRect, LineHeight, LineHeight);
  end;

  if State.ShowTicks then
  begin
    FrequencyValue := Max(State.Frequency, 1);
    Tick := State.Minimum;
    Canvas.Pen.Style := psSolid;
    Canvas.Pen.Color := State.TickColor;
    while Tick <= State.Maximum do
    begin
      if State.Maximum > State.Minimum then
        TickX := State.TrackRect.Left + MulDiv(Tick - State.Minimum,
          State.TrackRect.Width, State.Maximum - State.Minimum)
      else
        TickX := State.TrackRect.Left;
      Canvas.MoveTo(TickX, ChannelY + Scale(7, State.PPI));
      Canvas.LineTo(TickX, ChannelY + Scale(11, State.PPI));
      if Tick > State.Maximum - FrequencyValue then Break;
      Inc(Tick, FrequencyValue);
    end;
  end;

  ThumbRect := Rect(State.ThumbX - Scale(5, State.PPI), ChannelY - Scale(7, State.PPI),
    State.ThumbX + Scale(5, State.PPI), ChannelY + Scale(7, State.PPI));
  if State.Enabled then
  begin
    Canvas.Brush.Color := State.ThumbColor;
    Canvas.Pen.Color := State.ThumbBorderColor;
  end
  else
  begin
    Canvas.Brush.Color := State.DisabledColor;
    Canvas.Pen.Color := State.DisabledColor;
  end;
  Canvas.RoundRect(ThumbRect, LineHeight, LineHeight);

  if State.Focused and State.Enabled then
  begin
    FocusRect := State.ClientRect;
    InflateRect(FocusRect, -1, -1);
    Canvas.Brush.Style := bsClear;
    Canvas.Pen.Color := State.FillColor;
    Canvas.DrawFocusRect(FocusRect);
  end;
end;

end.

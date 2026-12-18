const
  WM_LBUTTONDOWN = $0201;
  WM_NCLBUTTONDOWN = $00A1;
  HTCAPTION = 2;
  WM_SYSCOMMAND = $0112;
  SC_MINIMIZE = $F020;
  DWMWA_WINDOW_CORNER_PREFERENCE = 33;
  DWMWCP_ROUND = 2;
  WM_SETFOCUS = $0007;
  WM_KILLFOCUS = $0008;
  WM_PAINT = $000F;
  WM_PRINTCLIENT = $0318;
  WM_QUERYUISTATE = $0129;
  UISF_HIDEFOCUS = 1;
  SRCCOPY = $00CC0020;
  HALFTONE = 4;
  SampleScale = 3;
  WM_MOUSEMOVE = $0200;
  WM_MOUSELEAVE = $02A3;
  TME_LEAVE = 2;
  BM_GETSTATE = $00F2;
  BST_PUSHED = 4;
  BackgroundLight = $F7F2F2;
  BackgroundDark = $1C1615;

type
  TMouseTrack = record
    Size, Flags: Cardinal;
    Window: HWND;
    HoverTime: Cardinal;
  end;

  TPaintData = record
    DC: Longint;
    Erase: Longint;
    Left, Top, Right, Bottom: Longint;
    Restore, IncUpdate: Longint;
    Reserved: array[0..31] of Byte;
  end;

var
  InstallTitle, PercentLabel, ScopeLabel, UpdateHint: TNewStaticText;
  ProgressTrack, PathField: TBitmapImage;
  DesktopShortcut: TNewCheckBox;
  LastPercent: Integer;
  OriginalDirChange: TNotifyEvent;
  DragProc, ControlProc: Longint;
  HoverControl: HWND;
  InnerHost, FinishHost: HWND;

function SetWindowSubclass(Wnd: HWND; Proc, Id, Ref: Longint): BOOL;
  external 'SetWindowSubclass@comctl32.dll stdcall setuponly';
function RemoveWindowSubclass(Wnd: HWND; Proc, Id: Longint): BOOL;
  external 'RemoveWindowSubclass@comctl32.dll stdcall setuponly';
function DefSubclassProc(Wnd: HWND; Msg: Cardinal; WParam, LParam: Longint): Longint;
  external 'DefSubclassProc@comctl32.dll stdcall setuponly';
function BeginPaint(Wnd: HWND; var Paint: TPaintData): Longint;
  external 'BeginPaint@user32.dll stdcall setuponly';
function EndPaint(Wnd: HWND; const Paint: TPaintData): BOOL;
  external 'EndPaint@user32.dll stdcall setuponly';
function CopyPixels(DC, X, Y, W, H, SourceDC, SX, SY, Operation: Longint): BOOL;
  external 'BitBlt@gdi32.dll stdcall setuponly';
function SetStretchBltMode(DC, Mode: Integer): Integer;
  external 'SetStretchBltMode@gdi32.dll stdcall setuponly';
function ScalePixels(DC, X, Y, W, H, SourceDC, SX, SY, SW, SH, Operation: Integer): BOOL;
  external 'StretchBlt@gdi32.dll stdcall setuponly';
function GetMessagePos: Longint;
  external 'GetMessagePos@user32.dll stdcall setuponly';
function TrackMouseEvent(var Track: TMouseTrack): BOOL;
  external 'TrackMouseEvent@user32.dll stdcall setuponly';
function DwmSetWindowAttribute(Wnd: HWND; Attribute: Cardinal; var Value: Integer; Size: Cardinal): Integer;
  external 'DwmSetWindowAttribute@dwmapi.dll stdcall setuponly';

// 顶部留白交给 Windows 拖动，路径输入框和选项保留自己的鼠标操作。
function HeaderMessage(Wnd: HWND; Msg: Cardinal; WParam, LParam, Id, Ref: Longint): Longint;
begin
  if (Msg = WM_LBUTTONDOWN) and ((LParam shr 16) < WizardForm.InnerNotebook.Top) then
    Result := SendMessage(WizardForm.Handle, WM_NCLBUTTONDOWN, HTCAPTION, GetMessagePos)
  else
    Result := DefSubclassProc(Wnd, Msg, WParam, LParam);
end;

procedure MinimizeClick(Sender: TObject);
begin
  SendMessage(WizardForm.Handle, WM_SYSCOMMAND, SC_MINIMIZE, 0);
end;

procedure CloseClick(Sender: TObject);
begin
  WizardForm.Close;
end;

procedure WindowAction(Page: TWinControl; RightOffset: Integer; const Glyph, HintText: String;
  Action: TNotifyEvent);
var
  Button: TNewStaticText;
begin
  Button := TNewStaticText.Create(WizardForm);
  Button.Parent := Page;
  Button.AutoSize := False;
  Button.SetBounds(WizardForm.ClientWidth - ScaleX(RightOffset + 32), ScaleY(30),
    ScaleX(32), ScaleY(26));
  Button.Alignment := taCenter;
  Button.StyleElements := [seClient, seBorder];
  Button.Font.Name := 'Segoe MDL2 Assets';
  Button.Font.Size := 10;
  if IsDarkInstallMode then Button.Font.Color := clWhite
  else if not HighContrastActive then Button.Font.Color := $393329;
  Button.Caption := Glyph;
  Button.Cursor := crHand;
  Button.Hint := HintText;
  Button.ShowHint := True;
  Button.OnClick := Action;
end;

procedure Secondary(LabelControl: TNewStaticText);
begin
  if HighContrastActive then Exit;
  LabelControl.StyleElements := [seClient, seBorder];
  if IsDarkInstallMode then
    LabelControl.Font.Color := $C9C3C1
  else
    LabelControl.Font.Color := $6B5F5F;
end;

procedure AddHeader(Page: TWinControl; const LogoFile: String; LeftEdge: Integer);
var
  Logo: TBitmapImage;
  Version: TNewStaticText;
begin
  Logo := TBitmapImage.Create(WizardForm);
  Logo.Parent := Page;
  Logo.BackColor := clNone;
  Logo.Stretch := True;
  Logo.PngImage.LoadFromFile(LogoFile);
  Logo.SetBounds(LeftEdge, ScaleY(24), ScaleX(156),
    ScaleX(156) * Logo.PngImage.Height div Logo.PngImage.Width);

  Version := TNewStaticText.Create(WizardForm);
  Version.Parent := Page;
  Version.Caption := 'v{#MyAppVersion}';
  Version.Left := Logo.Left + Logo.Width + ScaleX(12);
  Version.Top := Logo.Top + (Logo.Height - Version.Height) div 2;
  Secondary(Version);

  WindowAction(Page, 60, #$E921, CustomMessage('Minimize'), @MinimizeClick);
  WindowAction(Page, 24, #$E8BB, CustomMessage('Close'), @CloseClick);
end;

procedure InstallChrome(LeftEdge: Integer);
var
  Corner, OriginalWidth: Integer;
  LogoFile: String;
begin
  with WizardForm do
  begin
    OriginalWidth := ClientWidth;
    BorderStyle := bsNone;
    ClientWidth := OriginalWidth;
    ClientHeight := ScaleY(324);
    Corner := DWMWCP_ROUND;
    DwmSetWindowAttribute(Handle, DWMWA_WINDOW_CORNER_PREFERENCE, Corner, SizeOf(Corner));
    if IsDarkInstallMode then LogoFile := 'logo_lockup_dark.png'
    else LogoFile := 'logo_lockup.png';
    ExtractTemporaryFile(LogoFile);
    LogoFile := ExpandConstant('{tmp}\') + LogoFile;
    AddHeader(InnerPage, LogoFile, LeftEdge);
    AddHeader(FinishedPage, LogoFile, LeftEdge);
    DragProc := CreateCallback(@HeaderMessage);
    InnerHost := InnerPage.Handle;
    FinishHost := FinishedPage.Handle;
    SetWindowSubclass(InnerHost, DragProc, 1, 0);
    SetWindowSubclass(FinishHost, DragProc, 1, 0);
  end;
end;

procedure DeinitializeSetup;
begin
  if DragProc <> 0 then
  begin
    RemoveWindowSubclass(InnerHost, DragProc, 1);
    RemoveWindowSubclass(FinishHost, DragProc, 1);
  end;
  if ControlProc <> 0 then
  begin
    RemoveWindowSubclass(WizardForm.NextButton.Handle, ControlProc, 1);
    RemoveWindowSubclass(WizardForm.CancelButton.Handle, ControlProc, 1);
    RemoveWindowSubclass(WizardForm.DirBrowseButton.Handle, ControlProc, 1);
    RemoveWindowSubclass(DesktopShortcut.Handle, ControlProc, 1);
    RemoveWindowSubclass(WizardForm.RunList.Handle, ControlProc, 1);
    RemoveWindowSubclass(WizardForm.DirEdit.Handle, ControlProc, 1);
  end;
end;

function Heading(Page: TWinControl; const Text: String): TNewStaticText;
begin
  Result := TNewStaticText.Create(WizardForm);
  Result.Parent := Page;
  Result.AutoSize := False;
  Result.Caption := Text;
  Result.Font.Size := 16;
  Result.Font.Style := [fsBold];
  Result.SetBounds(0, 0, Page.ClientWidth, ScaleY(38));
end;

function UpdatingInPlace: Boolean;
begin
  with WizardForm do
    Result := (PrevAppDir <> '') and
      (CompareText(RemoveBackslashUnlessRoot(Trim(DirEdit.Text)),
        RemoveBackslashUnlessRoot(PrevAppDir)) = 0);
end;

procedure UpdateLocation;
begin
  UpdateHint.Visible := UpdatingInPlace;
  if UpdateHint.Visible then WizardForm.NextButton.Caption := CustomMessage('Update')
  else WizardForm.NextButton.Caption := SetupMessage(msgButtonInstall);
end;

procedure DirChanged(Sender: TObject);
begin
  if OriginalDirChange <> nil then OriginalDirChange(Sender);
  if WizardForm.CurPageID = wpSelectDir then UpdateLocation;
end;

function ShowShortcutOption: Boolean;
begin
  // 指定任务或应答文件的安装由 Inno 自己解析参数。
  Result := not WizardSilent and
    (ExpandConstant('{param:TASKS|*}') = '*') and
    (ExpandConstant('{param:MERGETASKS|*}') = '*') and
    (ExpandConstant('{param:LOADINF|*}') = '*');
end;

function PreviousShortcut: Boolean;
var
  Deselected, Key: String;
begin
  Result := True;
  if WizardForm.PrevAppDir = '' then Exit;
  // Inno 到任务页才构造任务列表，首屏从同一安装模式的卸载项读取上次选择。
  Key := 'Software\Microsoft\Windows\CurrentVersion\Uninstall\' +
    ExpandConstant('{#SetupSetting("AppId")}') + '_is1';
  if RegQueryStringValue(HKA, Key, 'Inno Setup: Deselected Tasks', Deselected) then
    Result := Pos(',desktopicon,', ',' + Lowercase(Deselected) + ',') = 0;
end;

function Accent: TColor;
begin
  if IsDarkInstallMode then Result := $C4ADFF
  else Result := $5A26B3;
end;

function PageColor: TColor;
begin
  if IsDarkInstallMode then Result := BackgroundDark
  else Result := BackgroundLight;
end;

function FieldColor: TColor;
begin
  if IsDarkInstallMode then Result := $2B2625
  else Result := clWhite;
end;

// GDI 的 RoundRect 在高 DPI 下仍会出现锯齿。只对圆角和图标超采样，文字按原尺寸渲染。
function Surface(W, H: Integer): TBitmap;
begin
  Result := TBitmap.Create;
  Result.Width := W * SampleScale;
  Result.Height := H * SampleScale;
  with Result.Canvas do
  begin
    Pen.Style := psClear;
    Brush.Color := PageColor;
    Rectangle(0, 0, Result.Width + 1, Result.Height + 1);
  end;
end;

procedure Composite(Target: TCanvas; Source: TBitmap; Y: Integer);
begin
  SetStretchBltMode(Target.Handle, HALFTONE);
  ScalePixels(Target.Handle, 0, Y, Source.Width div SampleScale, Source.Height div SampleScale,
    Source.Canvas.Handle, 0, 0, Source.Width, Source.Height, SRCCOPY);
end;

procedure RoundedFace(B: TBitmap; Fill: TColor; Focused: Boolean);
var
  Diameter, Inset: Integer;
begin
  Diameter := ScaleY(20) * SampleScale;
  Inset := 0;
  with B.Canvas do
  begin
    if Focused then
    begin
      Pen.Style := psSolid;
      Pen.Color := Accent;
      Pen.Width := ScaleY(2) * SampleScale;
      Inset := Pen.Width div 2;
    end;
    Brush.Color := Fill;
    RoundRect(Inset, Inset, B.Width - Inset, B.Height - Inset, Diameter, Diameter);
  end;
end;

procedure PaintField(Focused: Boolean);
var
  B: TBitmap;
  X, Y: Integer;
begin
  if PathField = nil then Exit;
  B := Surface(PathField.Width, PathField.Height);
  try
    RoundedFace(B, FieldColor, Focused);
    with B.Canvas do
    begin
      X := ScaleX(13 * SampleScale);
      Y := (B.Height - ScaleY(12 * SampleScale)) div 2;
      Pen.Style := psSolid;
      Pen.Color := Accent;
      Pen.Width := ScaleX(4);
      MoveTo(X, Y + ScaleY(2 * SampleScale));
      LineTo(X, Y);
      LineTo(X + ScaleX(6 * SampleScale), Y);
      LineTo(X + ScaleX(8 * SampleScale), Y + ScaleY(2 * SampleScale));
      LineTo(X + ScaleX(16 * SampleScale), Y + ScaleY(2 * SampleScale));
      LineTo(X + ScaleX(16 * SampleScale), Y + ScaleY(12 * SampleScale));
      LineTo(X, Y + ScaleY(12 * SampleScale));
      LineTo(X, Y + ScaleY(2 * SampleScale));
      LineTo(X + ScaleX(8 * SampleScale), Y + ScaleY(2 * SampleScale));
    end;
    Composite(PathField.Bitmap.Canvas, B, 0);
  finally
    B.Free;
  end;
  PathField.Invalidate;
end;

procedure FocusPath(Sender: TObject);
begin
  WizardForm.ActiveControl := WizardForm.DirEdit;
end;

function InkColor: TColor;
begin
  if IsDarkInstallMode then Result := $F1ECEC
  else Result := $1F1B1B;
end;

procedure DrawCheck(Target: TCanvas; Top, Size: Integer; Checked, Hover: Boolean);
var
  B: TBitmap;
  Radius, Border: Integer;
begin
  B := Surface(Size, Size);
  try
    Radius := ScaleY(8 * SampleScale);
    Border := ScaleY(2);
    with B.Canvas do
    begin
      Pen.Style := psSolid;
      Pen.Width := Border * 2;
      Pen.Color := clGray;
      Brush.Color := FieldColor;
      if Checked or Hover then Pen.Color := Accent;
      if Checked then Brush.Color := Accent;
      RoundRect(Border, Border, B.Width - Border, B.Height - Border, Radius, Radius);
      if Checked then
      begin
        if IsDarkInstallMode then Pen.Color := PageColor else Pen.Color := clWhite;
        Pen.Width := ScaleY(5);
        MoveTo(B.Width * 3 div 14, B.Height div 2);
        LineTo(B.Width * 6 div 14, B.Height * 10 div 14);
        LineTo(B.Width * 11 div 14, B.Height * 4 div 14);
      end;
    end;
    Composite(Target, B, Top);
  finally
    B.Free;
  end;
end;

// 保留原生按钮的键盘、焦点、默认动作和读屏语义，仅在绘制时换用应用配色。
procedure DrawAction(Control: TWinControl; DC: Longint);
var
  Buffer, Face: TBitmap;
  Fill, Ink: TColor;
  Text: String;
  W, H, X, Y, D: Integer;
  Hover, Pressed, Primary, IsCheck, Checked, ShowFocus: Boolean;
begin
  W := Control.ClientWidth;
  H := Control.ClientHeight;
  if (W <= 0) or (H <= 0) then Exit;
  Hover := Control.Handle = HoverControl;
  ShowFocus := Control.Focused and
    ((SendMessage(Control.Handle, WM_QUERYUISTATE, 0, 0) and UISF_HIDEFOCUS) = 0);
  Pressed := False;
  if Control <> WizardForm.RunList then
    Pressed := (SendMessage(Control.Handle, BM_GETSTATE, 0, 0) and BST_PUSHED) <> 0;
  Primary := Control = WizardForm.NextButton;
  IsCheck := (Control = DesktopShortcut) or (Control = WizardForm.RunList);
  Fill := PageColor;
  Ink := InkColor;
  if Primary then
  begin
    Fill := Accent;
    if IsDarkInstallMode then Ink := $271126 else Ink := clWhite;
    if Pressed then
    begin
      if IsDarkInstallMode then Fill := $AA83F3 else Fill := $431781;
    end
    else if Hover then
    begin
      if IsDarkInstallMode then Fill := $D4C2FF else Fill := $6C37C5;
    end;
  end
  else if Pressed or Hover or (Control = WizardForm.DirBrowseButton) then
  begin
    Fill := FieldColor;
    if Hover then Ink := Accent;
  end;
  if not Control.Enabled then
  begin
    Fill := FieldColor;
    Ink := clGray;
  end;
  Buffer := TBitmap.Create;
  try
    Buffer.Width := W;
    Buffer.Height := H;
    with Buffer.Canvas do
    begin
      Pen.Style := psClear;
      Brush.Color := PageColor;
      Rectangle(0, 0, W + 1, H + 1);
      Font.Assign(WizardForm.Font);
      if IsCheck then
      begin
        if Control = DesktopShortcut then
        begin
          Text := DesktopShortcut.Caption;
          Checked := DesktopShortcut.Checked;
        end
        else
        begin
          Text := WizardForm.RunList.ItemCaption[0];
          Checked := WizardForm.RunList.Checked[0];
        end;
        D := ScaleY(14);
        DrawCheck(Buffer.Canvas, (H - D) div 2, D, Checked, Hover);
        X := D + ScaleX(8);
      end
      else
      begin
        Face := Surface(W, H);
        try
          RoundedFace(Face, Fill, False);
          Composite(Buffer.Canvas, Face, 0);
        finally
          Face.Free;
        end;
        Text := TNewButton(Control).Caption;
        StringChangeEx(Text, '&', '', True);
        if Primary then Font.Style := [fsBold];
        X := (W - TextWidth(Text)) div 2;
      end;
      Brush.Style := bsClear;
      Font.Color := Ink;
      Y := (H - TextHeight(Text)) div 2;
      if Pressed then Y := Y + 1;
      TextOut(X, Y, Text);
      if ShowFocus and not Hover then
      begin
        Pen.Style := psSolid;
        Pen.Color := Ink;
        Pen.Width := ScaleY(1);
        MoveTo(X, Y + TextHeight(Text) + 1);
        LineTo(X + TextWidth(Text), Y + TextHeight(Text) + 1);
      end;
    end;
    CopyPixels(DC, 0, 0, W, H, Buffer.Canvas.Handle, 0, 0, SRCCOPY);
  finally
    Buffer.Free;
  end;
end;

function ControlMessage(Wnd: HWND; Msg: Cardinal; WParam, LParam, Id, Ref: Longint): Longint;
var
  Control: TWinControl;
  Paint: TPaintData;
  Track: TMouseTrack;
  DC: Longint;
begin
  if Ref = 0 then
  begin
    Result := DefSubclassProc(Wnd, Msg, WParam, LParam);
    if (Msg = WM_SETFOCUS) or (Msg = WM_KILLFOCUS) then PaintField(Msg = WM_SETFOCUS);
    Exit;
  end;
  case Ref of
    1: Control := WizardForm.NextButton;
    2: Control := WizardForm.CancelButton;
    3: Control := WizardForm.DirBrowseButton;
    4: Control := DesktopShortcut;
    5: Control := WizardForm.RunList;
  end;
  if Msg = WM_PAINT then
  begin
    DC := BeginPaint(Wnd, Paint);
    try
      DrawAction(Control, DC);
    finally
      EndPaint(Wnd, Paint);
    end;
    Result := 0;
    Exit;
  end;
  if Msg = WM_PRINTCLIENT then
  begin
    DrawAction(Control, WParam);
    Result := 0;
    Exit;
  end;
  if (Msg = WM_MOUSEMOVE) and (HoverControl <> Wnd) then
  begin
    Track.Size := SizeOf(Track);
    Track.Flags := TME_LEAVE;
    Track.Window := Wnd;
    Track.HoverTime := 0;
    if TrackMouseEvent(Track) then
    begin
      HoverControl := Wnd;
      Control.Invalidate;
    end;
  end
  else if Msg = WM_MOUSELEAVE then
  begin
    if HoverControl = Wnd then HoverControl := 0;
    Control.Invalidate;
  end;
  Result := DefSubclassProc(Wnd, Msg, WParam, LParam);
end;

procedure StyleControls;
begin
  if HighContrastActive then Exit;
  ControlProc := CreateCallback(@ControlMessage);
  SetWindowSubclass(WizardForm.DirEdit.Handle, ControlProc, 1, 0);
  SetWindowSubclass(WizardForm.NextButton.Handle, ControlProc, 1, 1);
  SetWindowSubclass(WizardForm.CancelButton.Handle, ControlProc, 1, 2);
  SetWindowSubclass(WizardForm.DirBrowseButton.Handle, ControlProc, 1, 3);
  SetWindowSubclass(DesktopShortcut.Handle, ControlProc, 1, 4);
end;

procedure PaintProgress(Percent: Integer);
var
  W, H, Filled: Integer;
  B: TBitmap;
begin
  if ProgressTrack = nil then Exit;
  B := Surface(ProgressTrack.Width, ProgressTrack.Height);
  try
    W := B.Width;
    H := B.Height;
    Filled := W * Percent div 100;
    with B.Canvas do
    begin
      if IsDarkInstallMode then Brush.Color := $393239
      else Brush.Color := $E8E2E2;
      RoundRect(0, 0, W, H, H, H);
      Brush.Color := Accent;
      if Filled > 0 then RoundRect(0, 0, Filled, H, H, H);
    end;
    Composite(ProgressTrack.Bitmap.Canvas, B, 0);
  finally
    B.Free;
  end;
  ProgressTrack.Invalidate;
end;

procedure InitializeWizard;
var
  Gap, LeftEdge, ContentWidth, BodyTop, ButtonWidth, Bottom, RowHeight: Integer;
  Scope: String;
  DirectoryTitle: TNewStaticText;
begin
  LastPercent := -1;
  LeftEdge := ScaleX(32);
  InstallChrome(LeftEdge);
  with WizardForm do
  begin
    ContentWidth := ClientWidth - LeftEdge * 2;
    BodyTop := ScaleY(86);
    Gap := ScaleX(12);
    RowHeight := ScaleY(38);
    Bottom := ClientHeight - ScaleY(24) - RowHeight;
    ButtonWidth := ScaleX(120);
    NextButton.SetBounds(ClientWidth - LeftEdge - ButtonWidth, Bottom, ButtonWidth, RowHeight);
    CancelButton.SetBounds(NextButton.Left - Gap - ScaleX(88), Bottom, ScaleX(88), RowHeight);
    BackButton.SetBounds(CancelButton.Left - Gap - ScaleX(88), Bottom, ScaleX(88), RowHeight);
    NextButton.Font.Style := [fsBold];

    ScopeLabel := TNewStaticText.Create(WizardForm);
    ScopeLabel.Parent := WizardForm;
    if IsAdminInstallMode then Scope := CustomMessage('AllUsers')
    else Scope := CustomMessage('CurrentUser');
    ScopeLabel.Caption := Scope;
    ScopeLabel.Left := LeftEdge;
    ScopeLabel.Top := Bottom + (RowHeight - ScopeLabel.Height) div 2;
    Secondary(ScopeLabel);

    // 保留原生路径编辑框及浏览对话框，路径检查、剩余空间和 /DIR 参数由 Inno 处理。
    OuterNotebook.Height := Bottom - ScaleY(8);
    MainPanel.Visible := False;
    InnerNotebook.SetBounds(LeftEdge, BodyTop, ContentWidth, OuterNotebook.Height - BodyTop);
    SelectDirBitmapImage.Visible := False;
    SelectDirLabel.Visible := False;
    SelectDirBrowseLabel.Visible := False;
    DirectoryTitle := Heading(SelectDirPage, SetupMessage(msgWizardSelectDir));
    DirectoryTitle.Width := ContentWidth div 2;
    DirectoryTitle.FocusControl := DirEdit;
    DiskSpaceLabel.AutoSize := False;
    DiskSpaceLabel.Alignment := taRightJustify;
    DiskSpaceLabel.SetBounds(ContentWidth div 2, ScaleY(8), ContentWidth div 2, ScaleY(24));
    Secondary(DiskSpaceLabel);
    DirBrowseButton.SetBounds(ContentWidth - ScaleX(100), ScaleY(44), ScaleX(100), ScaleY(40));
    DirEdit.Font.Size := 10;
    DirEdit.AutoSelect := False;
    if not HighContrastActive then
    begin
      DirEdit.StyleElements := [];
      DirEdit.BorderStyle := bsNone;
      DirEdit.Color := FieldColor;
      DirEdit.Font.Color := InkColor;
      PathField := TBitmapImage.Create(WizardForm);
      PathField.Parent := SelectDirPage;
      PathField.SetBounds(0, DirBrowseButton.Top, DirBrowseButton.Left - Gap, DirBrowseButton.Height);
      PathField.Bitmap.Width := PathField.Width;
      PathField.Bitmap.Height := PathField.Height;
      PathField.Cursor := crIBeam;
      PathField.OnClick := @FocusPath;
      PaintField(False);
      DirEdit.SetBounds(ScaleX(40), DirBrowseButton.Top + (DirBrowseButton.Height - DirEdit.Height) div 2,
        PathField.Width - ScaleX(52), DirEdit.Height);
    end
    else
      DirEdit.SetBounds(0, DirBrowseButton.Top + (DirBrowseButton.Height - DirEdit.Height) div 2,
        DirBrowseButton.Left - Gap, DirEdit.Height);
    DesktopShortcut := TNewCheckBox.Create(WizardForm);
    DesktopShortcut.Parent := SelectDirPage;
    DesktopShortcut.Caption := CustomMessage('CreateDesktopIcon');
    DesktopShortcut.SetBounds(0, ScaleY(100), ContentWidth div 2, ScaleY(24));
    DesktopShortcut.Visible := ShowShortcutOption;
    DesktopShortcut.Checked := PreviousShortcut;
    UpdateHint := TNewStaticText.Create(WizardForm);
    UpdateHint.Parent := SelectDirPage;
    UpdateHint.Caption := CustomMessage('KeepData');
    UpdateHint.Top := ScaleY(134);
    OriginalDirChange := DirEdit.OnChange;
    DirEdit.OnChange := @DirChanged;
    Secondary(UpdateHint);

    InstallTitle := Heading(InstallingPage, SetupMessage(msgWizardInstalling));
    InstallTitle.Width := ContentWidth - ScaleX(84);
    PercentLabel := TNewStaticText.Create(WizardForm);
    PercentLabel.Parent := InstallingPage;
    PercentLabel.AutoSize := False;
    PercentLabel.Alignment := taRightJustify;
    PercentLabel.Font.Size := 14;
    PercentLabel.Font.Style := [fsBold];
    PercentLabel.Caption := '0%';
    if not HighContrastActive then
    begin
      PercentLabel.StyleElements := [seClient, seBorder];
      PercentLabel.Font.Color := Accent;
    end;
    PercentLabel.SetBounds(ContentWidth - ScaleX(80), ScaleY(4), ScaleX(80), ScaleY(32));
    ProgressGauge.SetBounds(0, ScaleY(54), ContentWidth, ScaleY(6));
    if not HighContrastActive then
    begin
      ProgressTrack := TBitmapImage.Create(WizardForm);
      ProgressTrack.Parent := InstallingPage;
      ProgressTrack.SetBounds(0, ProgressGauge.Top, ContentWidth, ProgressGauge.Height);
      ProgressTrack.Bitmap.Width := ContentWidth;
      ProgressTrack.Bitmap.Height := ProgressGauge.Height;
      ProgressGauge.Visible := False;
      PaintProgress(0);
    end;
    StatusLabel.SetBounds(0, ScaleY(86), ContentWidth, ScaleY(28));
    FilenameLabel.Visible := False;
    StyleControls;
    Caption := SetupMessage(msgSetupAppTitle) + '  ·  Han1meWinPlus';
  end;
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := PageID = wpSelectTasks;
  // 任务列表在离开目录页之后才填充，此时写入才能覆盖默认选项。
  if Result and DesktopShortcut.Visible then
  begin
    if DesktopShortcut.Checked then WizardSelectTasks('desktopicon')
    else WizardSelectTasks('!desktopicon');
  end;
end;

procedure CurPageChanged(CurPageID: Integer);
var
  LeftEdge, BodyTop, ContentWidth: Integer;
  Updating: Boolean;
begin
  with WizardForm do
  begin
    Updating := UpdatingInPlace;
    LeftEdge := InnerNotebook.Left;
    ContentWidth := InnerNotebook.Width;
    BodyTop := InnerNotebook.Top;
    ScopeLabel.Visible := not BackButton.Visible;
    case CurPageID of
      wpPreparing:
        begin
          // 文件被占用时，给进程列表和关闭选项各自留出空间。
          PreparingMemo.Height := ScaleY(48);
          PreparingLabel.WordWrap := True;
          PreparingLabel.AdjustHeight;
          PreparingMemo.Top := PreparingLabel.Top + PreparingLabel.Height + ScaleY(8);
          PreparingYesRadio.Top := PreparingMemo.Top + ScaleY(56);
          PreparingNoRadio.Top := PreparingYesRadio.Top + ScaleY(24);
        end;
      wpSelectDir:
        begin
          UpdateLocation;
          if not WizardSilent then ActiveControl := NextButton;
        end;
      wpInstalling:
        begin
          if Updating then InstallTitle.Caption := CustomMessage('Updating');
          CancelButton.Left := NextButton.Left + NextButton.Width - CancelButton.Width;
        end;
      wpFinished:
        begin
          if Updating then FinishedHeadingLabel.Caption := CustomMessage('FinishedUpdate');
          FinishedHeadingLabel.Font.Name := Font.Name;
          FinishedHeadingLabel.Font.Size := 16;
          FinishedHeadingLabel.Font.Style := [fsBold];
          FinishedHeadingLabel.SetBounds(LeftEdge, BodyTop, ContentWidth, ScaleY(38));
          FinishedLabel.SetBounds(LeftEdge, BodyTop + ScaleY(48), ContentWidth, ScaleY(44));
          // 重启提示或多项启动任务仍由 Inno 自己布局和处理。
          if (ControlProc <> 0) and RunList.Visible and (RunList.Items.Count = 1) then
          begin
            RunList.MinItemHeight := ScaleY(24);
            RunList.SetBounds(LeftEdge, BodyTop + ScaleY(98), ContentWidth, ScaleY(24));
            SetWindowSubclass(RunList.Handle, ControlProc, 1, 5);
          end
          else
            RunList.SetBounds(LeftEdge, BodyTop + ScaleY(98), ContentWidth, ScaleY(48));
          YesRadio.SetBounds(LeftEdge, BodyTop + ScaleY(98), ContentWidth, ScaleY(24));
          NoRadio.SetBounds(LeftEdge, BodyTop + ScaleY(126), ContentWidth, ScaleY(24));
        end;
    end;
  end;
end;

procedure CurInstallProgressChanged(CurProgress, MaxProgress: Integer);
var
  Percent: Integer;
begin
  if MaxProgress <= 0 then Exit;
  Percent := Int64(CurProgress) * 100 div MaxProgress;
  if Percent = LastPercent then Exit;
  LastPercent := Percent;
  PaintProgress(Percent);
  PercentLabel.Caption := IntToStr(Percent) + '%';
end;

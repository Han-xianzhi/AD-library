//==============================================================================
//  RunClassify.pas  -  Altium Designer 21 DelphiScript  (pure ASCII)
//
//  Auto-cleans footprint names (* -> ¡Á, _/space -> -, fixes typos/duplicates)
//  and copies footprints from source libraries into the 11 target libraries.
//
//  Key points:
//    * Copy only, never delete. Source footprints are left untouched.
//    * Start with DRY_RUN := True to preview in RunClassify-log.txt;
//      set DRY_RUN := False to copy into target libraries and save.
//    * Routing:
//        - pad count = 0        -> 11-ARCHIVE.PcbLib  (ZERO-PAD)
//        - name has "duplicate" -> 11-ARCHIVE.PcbLib
//        - no rule matched      -> 10-MISC-TEMP.PcbLib (logged)
//==============================================================================

Var
    DRY_RUN     : Boolean;
    WRITE_LOG   : Boolean;
    MAX_PER_RUN : Integer;

    LibDir      : String;
    LogFile     : String;

    GProcessed  : Integer;
    GCopied     : Integer;
    GSkipped    : Integer;
    GZeroPads   : Integer;
    GUnmatched  : Integer;

//------------------------------------------------------------------------------
//  Log: append one line to the text log file.
//------------------------------------------------------------------------------
Procedure LogMsg(Msg : String);
Var
    L : TStringList;
Begin
    If Not WRITE_LOG Then Exit;
    If LogFile = '' Then Exit;
    L := TStringList.Create;
    Try
        If FileExists(LogFile) Then
            L.LoadFromFile(LogFile);
        L.Add(Msg);
        L.SaveToFile(LogFile);
    Finally
        L.Free;
    End;
End;

//------------------------------------------------------------------------------
//  Safe replace-all without set literal [rfReplaceAll].
//------------------------------------------------------------------------------
Function ReplaceAllStr(Const Src, OldSub, NewSub : String) : String;
Var
    Res    : String;
    P      : Integer;
    OldLen : Integer;
Begin
    Res := Src;
    OldLen := Length(OldSub);
    If OldLen = 0 Then
    Begin
        Result := Res;
        Exit;
    End;
    P := Pos(OldSub, Res);
    While P > 0 Do
    Begin
        Delete(Res, P, OldLen);
        Insert(NewSub, Res, P);
        P := Pos(OldSub, Res);
    End;
    Result := Res;
End;

//------------------------------------------------------------------------------
//  The 11 target library file names.
//------------------------------------------------------------------------------
Function TargetLibName(Idx : Integer) : String;
Begin
    Case Idx Of
        0 : Result := '01-POWER-PASSIVE.PcbLib';
        1 : Result := '02-DISCRETE-SEMI.PcbLib';
        2 : Result := '03-IC-GENERAL.PcbLib';
        3 : Result := '04-CONN-INTERNAL.PcbLib';
        4 : Result := '05-CONN-IO.PcbLib';
        5 : Result := '06-OPTO-SENSOR.PcbLib';
        6 : Result := '07-RF-CLOCK.PcbLib';
        7 : Result := '08-ELECTRO-MECH.PcbLib';
        8 : Result := '09-MECH-FIDUCIAL.PcbLib';
        9 : Result := '10-MISC-TEMP.PcbLib';
        10: Result := '11-ARCHIVE.PcbLib';
        Else Result := '';
    End;
End;

//------------------------------------------------------------------------------
//  Source library count and file names in LibDir.
//------------------------------------------------------------------------------
Function SourceLibCount : Integer;
Begin
    Result := 10;
End;

Function SourceLibName(Idx : Integer) : String;
Begin
    Case Idx Of
        0 : Result := 'ÌùÆ¬.PcbLib';
        1 : Result := '²å¼þ.PcbLib';
        2 : Result := 'IDC×ù×Ó10-64PIN.PcbLib';
        3 : Result := 'MX1.25.PcbLib';
        4 : Result := 'PH2.0.PcbLib';
        5 : Result := 'RJ45.PcbLib';
        6 : Result := 'SOT·â×°.PcbLib';
        7 : Result := 'TQFP·â×°.PcbLib';
        8 : Result := 'VH3.96²å×ù.PcbLib';
        9 : Result := 'XH2.54²å×ù.PcbLib';
        Else Result := '';
    End;
End;

Function Up(S : String) : String;
Begin
    Result := UpperCase(S);
End;

//------------------------------------------------------------------------------
//  Auto-clean name: uppercase, '*' -> '¡Á', fix typos/duplicates, '-' cleanup.
//------------------------------------------------------------------------------
Function CleanName(S : String) : String;
Var
    R : String;
Begin
    R := Trim(Up(S));
    R := ReplaceAllStr(R, 'TQPF80',       'TQFP-80');
    R := ReplaceAllStr(R, 'TQPF',         'TQFP');
    R := ReplaceAllStr(R, 'MX 1.25',      'MX1.25');
    R := ReplaceAllStr(R, 'SIM-SMD-SIM-', 'SIM-SMD-');
    R := ReplaceAllStr(R, ' - DUPLICATE', '-DUPLICATE');
    R := ReplaceAllStr(R, '*',            '¡Á');
    R := ReplaceAllStr(R, '_',            '-');
    R := ReplaceAllStr(R, ' ',            '-');
    While Pos('--', R) > 0 Do
        R := ReplaceAllStr(R, '--', '-');
    While (Length(R) > 0) And (R[1] = '-') Do Delete(R, 1, 1);
    While (Length(R) > 0) And (R[Length(R)] = '-') Do Delete(R, Length(R), 1);
    Result := R;
End;

//------------------------------------------------------------------------------
//  Pad count: iterate the footprint's primitives and count pads.
//------------------------------------------------------------------------------
Function CountPads(Comp) : Integer;
Var
    GIter;
    Prim;
    N : Integer;
Begin
    N := 0;
    If Comp = Nil Then
    Begin
        Result := 0;
        Exit;
    End;
    GIter := Comp.GroupIterator_Create;
    Try
        If GIter <> Nil Then
        Begin
            Prim := GIter.FirstPCBObject;
            While Prim <> Nil Do
            Begin
                If Prim.ObjectId = ePadObject Then
                    Inc(N);
                Prim := GIter.NextPCBObject;
            End;
        End;
    Finally
        If GIter <> Nil Then
            Comp.GroupIterator_Destroy(GIter);
    End;
    Result := N;
End;

//------------------------------------------------------------------------------
//  Rule match on cleaned name (NameC):
//  return target index 0..10, or -1 = unmatched (-> 10-MISC-TEMP).
//------------------------------------------------------------------------------
Function FindTargetIndex(NameC : String) : Integer;
Begin
    If Pos('DUPLICATE', NameC) > 0 Then Begin Result := 10; Exit; End;

    // 03 IC GENERAL (index 2)
    If (Pos('BGA',NameC)=1) Or (Pos('FBGA',NameC)=1) Or (Pos('LGA',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('IC-',NameC)=1) Or (Pos('MCU-',NameC)=1) Or (Pos('CPU-',NameC)=1) Or (Pos('MOD-',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('LDO-',NameC)=1) Or (Pos('DCDC-',NameC)=1) Or (Pos('DCUP-',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('SOP',NameC)=1) Or (Pos('SO-',NameC)=1) Or (Pos('SO8',NameC)=1) Or (Pos('SO16',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('MSOP',NameC)=1) Or (Pos('SSOP',NameC)=1) Or (Pos('TSSOP',NameC)=1) Or (Pos('PSOP',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('QFN',NameC)=1) Or (Pos('WQFN',NameC)=1) Or (Pos('WSON',NameC)=1) Or (Pos('USON',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('QFP',NameC)=1) Or (Pos('EQFP',NameC)=1) Or (Pos('TQFP',NameC)=1) Or (Pos('LQFP',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('DFN',NameC)=1) Or (Pos('TDFN',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('DDR3',NameC)=1) Or (Pos('QUAD',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('APX',NameC)=1) Or (Pos('MAX232',NameC)=1) Or (Pos('CS86',NameC)=1) Or (Pos('STC8',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('ESP32',NameC)=1) Or (Pos('W25Q',NameC)=1) Or (Pos('MP1584',NameC)=1) Or (Pos('MP4462',NameC)=1) Then Begin Result:=2; Exit; End;
    If (Pos('SX1308',NameC)=1) Or (Pos('SGM89',NameC)=1) Or (Pos('SSS16',NameC)=1) Or (Pos('RD05',NameC)=1) Then Begin Result:=2; Exit; End;
    If Pos('NUP51',NameC)=1 Then Begin Result:=2; Exit; End;

    // 06 OPTO SENSOR (index 5)
    If (Pos('LED',NameC)=1) Or (Pos('2835',NameC)=1) Or (Pos('3528',NameC)=1) Then Begin Result:=5; Exit; End;
    If (Pos('1010-LED',NameC)=1) Or (Pos('SMD2025',NameC)=1) Or (Pos('1.14',NameC)=1) Then Begin Result:=5; Exit; End;
    If (Pos('LCD',NameC)=1) Or (Pos('BMP280',NameC)=1) Or (Pos('MIC-',NameC)=1) Then Begin Result:=5; Exit; End;
    If Pos('OPTO',NameC)>0 Then Begin Result:=5; Exit; End;
    If (Pos('TLP',NameC)=1) Or (Pos('PC817',NameC)=1) Or (Pos('EL817',NameC)=1) Then Begin Result:=5; Exit; End;
    If Pos('IF-2928',NameC)=1 Then Begin Result:=5; Exit; End;

    // 01 POWER PASSIVE (index 0)
    If (Pos('R-',NameC)=1) Or (Pos('R0',NameC)=1) Or (Pos('R1',NameC)=1) Or (Pos('R2',NameC)=1) Then Begin Result:=0; Exit; End;
    If (Pos('C-',NameC)=1) Or (Pos('C0',NameC)=1) Or (Pos('C1',NameC)=1) Or (Pos('C3',NameC)=1) Or (Pos('C47',NameC)=1) Then Begin Result:=0; Exit; End;
    If (Pos('L-',NameC)=1) Or (Pos('L0',NameC)=1) Or (Pos('L1',NameC)=1) Or (Pos('L2',NameC)=1) Or (Pos('L7',NameC)=1) Then Begin Result:=0; Exit; End;
    If (Pos('0402-',NameC)=1) Or (Pos('0603-',NameC)=1) Or (Pos('0805-',NameC)=1) Or (Pos('1206-',NameC)=1) Then Begin Result:=0; Exit; End;
    If (Pos('RP',NameC)=1) Or (Pos('TANT',NameC)=1) Or (Pos('CAP',NameC)=1) Or (Pos('IND',NameC)=1) Or (Pos('RES',NameC)=1) Then Begin Result:=0; Exit; End;
    If (Pos('FB',NameC)=1) Or (Pos('NR60',NameC)=1) Or (Pos('AXIAL',NameC)=1) Then Begin Result:=0; Exit; End;

    // 02 DISCRETE SEMI (index 1)
    If (Pos('D-',NameC)=1) Or (Pos('DO-',NameC)=1) Or (Pos('SOD',NameC)=1) Then Begin Result:=1; Exit; End;
    If (Pos('SOT',NameC)=1) Or (Pos('TSOT',NameC)=1) Or (Pos('SC-89',NameC)=1) Then Begin Result:=1; Exit; End;
    If (Pos('SC-',NameC)=1) Or (Pos('SC7',NameC)=1) Or (Pos('SC8',NameC)=1) Then Begin Result:=1; Exit; End;
    If (Pos('TO-',NameC)=1) Or (Pos('TVS',NameC)=1) Or (Pos('ESD',NameC)=1) Or (Pos('GDT',NameC)=1) Then Begin Result:=1; Exit; End;
    If (Pos('SMB',NameC)=1) Or (Pos('SMC',NameC)=1) Then Begin Result:=1; Exit; End;
    If (Pos('M7',NameC)=1) Or (Pos('D1206',NameC)=1) Or (Pos('M4S',NameC)=1) Then Begin Result:=1; Exit; End;

    // 04 CONN INTERNAL (index 3)
    If (Pos('HDR',NameC)=1) Or (Pos('IDC',NameC)=1) Or (Pos('FI-SMD',NameC)=1) Then Begin Result:=3; Exit; End;
    If (Pos('PH',NameC)=1) Or (Pos('XH',NameC)=1) Or (Pos('VH',NameC)=1) Or (Pos('MX',NameC)=1) Then Begin Result:=3; Exit; End;
    If (Pos('FPC',NameC)=1) Or (Pos('FFC',NameC)=1) Then Begin Result:=3; Exit; End;
    If (Pos('CON',NameC)=1) Or (Pos('PIN-',NameC)=1) Then Begin Result:=3; Exit; End;
    If (Pos('PIC',NameC)=1) Or (Pos('PLC',NameC)=1) Or (Pos('SIP',NameC)=1) Or (Pos('DIP',NameC)=1) Then Begin Result:=3; Exit; End;
    If (Pos('JUMPER',NameC)=1) Or (Pos('2EDG',NameC)=1) Or (Pos('EDG',NameC)=1) Then Begin Result:=3; Exit; End;
    If (Pos('2.54X',NameC)=1) Or (Pos('3.96-',NameC)=1) Then Begin Result:=3; Exit; End;

    // 05 CONN IO (index 4)
    If (Pos('USB',NameC)=1) Or (Pos('TYPE-C',NameC)=1) Or (Pos('MICRO',NameC)=1) Then Begin Result:=4; Exit; End;
    If (Pos('RJ45',NameC)=1) Or (Pos('HR911',NameC)=1) Or (Pos('HY951',NameC)=1) Then Begin Result:=4; Exit; End;
    If Pos('HDMI',NameC)=1 Then Begin Result:=4; Exit; End;
    If (Pos('SIM',NameC)=1) Or (Pos('TF',NameC)=1) Or (Pos('TFCARD',NameC)=1) Or (Pos('MICROSD',NameC)=1) Then Begin Result:=4; Exit; End;
    If (Pos('DC-',NameC)=1) Or (Pos('DC0',NameC)=1) Or (Pos('DC00',NameC)=1) Or (Pos('DC-JACK',NameC)=1) Then Begin Result:=4; Exit; End;
    If (Pos('DB9',NameC)=1) Or (Pos('AUDIO',NameC)=1) Or (Pos('AV4',NameC)=1) Or (Pos('PJ-',NameC)=1) Then Begin Result:=4; Exit; End;
    If Pos('M.2',NameC)=1 Then Begin Result:=4; Exit; End;

    // 07 RF CLOCK (index 6)
    If (Pos('XTAL',NameC)=1) Or (Pos('Y-',NameC)=1) Then Begin Result:=6; Exit; End;
    If (Pos('CRYSTAL',NameC)=1) Or (Pos('CR1220',NameC)=1) Or (Pos('32.768K',NameC)=1) Then Begin Result:=6; Exit; End;
    If (Pos('HC-49',NameC)=1) Or (Pos('OSC',NameC)=1) Then Begin Result:=6; Exit; End;
    If (Pos('3225',NameC)=1) Or (Pos('3215',NameC)=1) Or (Pos('2520',NameC)=1) Or (Pos('X3225',NameC)=1) Then Begin Result:=6; Exit; End;
    If (Pos('SMA',NameC)=1) Or (Pos('IPEX',NameC)=1) Or (Pos('ANT',NameC)=1) Or (Pos('GSM-ANT',NameC)=1) Then Begin Result:=6; Exit; End;
    If (Pos('FC-135',NameC)=1) Or (Pos('FCU760',NameC)=1) Then Begin Result:=6; Exit; End;
    If (Pos('TRAN',NameC)=1) Or (Pos('XFMR',NameC)=1) Or (Pos('SDCW',NameC)=1) Then Begin Result:=6; Exit; End;

    // 08 ELECTRO MECH (index 7)
    If (Pos('KEY',NameC)=1) Or (Pos('SW-',NameC)=1) Or (Pos('BUZZ',NameC)=1) Then Begin Result:=7; Exit; End;
    If (Pos('RELAY',NameC)=1) Or (Pos('FUSE',NameC)=1) Or (Pos('F-',NameC)=1) Or (Pos('KSD',NameC)=1) Then Begin Result:=7; Exit; End;
    If (Pos('VR5',NameC)=1) Or (Pos('RW9',NameC)=1) Or (Pos('RW3',NameC)=1) Or (Pos('R3296',NameC)=1) Then Begin Result:=7; Exit; End;
    If (Pos('RAC',NameC)=1) Or (Pos('EC11',NameC)=1) Or (Pos('PJ325',NameC)=1) Or (Pos('PTD902',NameC)=1) Then Begin Result:=7; Exit; End;
    If (Pos('CD8',NameC)=1) Or (Pos('CD10',NameC)=1) Or (Pos('CB5',NameC)=1) Or (Pos('CDF',NameC)=1) Then Begin Result:=7; Exit; End;
    If (Pos('CAP4',NameC)=1) Or (Pos('CAP5',NameC)=1) Or (Pos('CAP6',NameC)=1) Or (Pos('CAP8',NameC)=1) Or (Pos('CAP10',NameC)=1) Then Begin Result:=7; Exit; End;
    If Pos('220V',NameC)=1 Then Begin Result:=7; Exit; End;

    // 09 MECH FIDUCIAL (index 8)
    If (Pos('HOLE',NameC)=1) Or (Pos('MARK',NameC)=1) Or (Pos('TEST',NameC)=1) Then Begin Result:=8; Exit; End;
    If (Pos('TP',NameC)=1) Or (Pos('KONG',NameC)=1) Or (Pos('T-',NameC)=1) Then Begin Result:=8; Exit; End;

    Result := -1;
End;

Function OpenLib(Path : String; Var OutDoc) : Variant;
Var
    Doc;
    Lib;
Begin
    OutDoc := Nil;
    If PCBServer = Nil Then
    Begin
        Result := Nil;
        Exit;
    End;
    Lib := PCBServer.GetPCBLibraryByPath(Path);
    If Lib = Nil Then
    Begin
        Doc := Client.OpenDocument('PCBLIB', Path);
        OutDoc := Doc;
        If Doc <> Nil Then
            Lib := PCBServer.GetPCBLibraryByPath(Path);
    End;
    Result := Lib;
End;

Function CloneFootprint(SrcComp, DstLib) : Variant;
Var
    C;
Begin
    Result := Nil;
    If (SrcComp = Nil) Or (DstLib = Nil) Then Exit;
    C := SrcComp.ReplicateWithChildren;
    If C = Nil Then
        C := SrcComp.Replicate;
    If C <> Nil Then
        C.Board := DstLib.Board;
    Result := C;
End;

Function ExistsInTarget(TgtLib; Const CleanN, RawN : String) : Boolean;
Begin
    Result := False;
    If TgtLib = Nil Then Exit;
    If TgtLib.GetComponentByName(CleanN) <> Nil Then
    Begin
        Result := True;
        Exit;
    End;
    If (RawN <> CleanN) And (TgtLib.GetComponentByName(RawN) <> Nil) Then
        Result := True;
End;

Procedure RunClassify;
Var
    Idx         : Integer;
    SrcFileName : String;
    SrcPath     : String;
    TgtFileName : String;
    TgtPath     : String;

    SrcDoc;
    SrcLib;
    TgtLib;
    TgtDoc;

    Iter;
    Comp;
    Clone;

    RawName     : String;
    NewName     : String;
    PadCount    : Integer;
    TgtIdx      : Integer;
    IsZeroPad   : Boolean;
    IsDuplicate : Boolean;
    StopBatch   : Boolean;

    LastTgtName : String;
    LastTgtDoc;
Begin
    // ============ CONFIG ============
    DRY_RUN     := True;        // True = preview only; set False to copy and save
    WRITE_LOG   := True;        // write text log
    MAX_PER_RUN := 0;           // batch limit (0 = unlimited)
    LibDir      := 'D:\Work\AD-library\';
    LogFile     := LibDir + 'RunClassify-log.txt';

    GProcessed  := 0;
    GCopied     := 0;
    GSkipped    := 0;
    GZeroPads   := 0;
    GUnmatched  := 0;
    StopBatch   := False;

    LastTgtName := '';
    LastTgtDoc  := Nil;

    If WRITE_LOG And FileExists(LogFile) Then
        DeleteFile(LogFile);

    LogMsg('========================================================');
    LogMsg('RunClassify  ' + DateTimeToStr(Now));
    If DRY_RUN Then
        LogMsg('[DRY_RUN preview] no library file will be modified.')
    Else
        LogMsg('[REAL RUN] footprints will be copied and saved.');
    LogMsg('Library dir: ' + LibDir);
    LogMsg('MAX_PER_RUN=' + IntToStr(MAX_PER_RUN));
    LogMsg('========================================================');

    If PCBServer = Nil Then
    Begin
        LogMsg('[ERROR] PCBServer is Nil. Open a PCB or PcbLib document first.');
        ShowMessage('PCBServer is Nil. Open a PCB or PcbLib document first.');
        Exit;
    End;

    For Idx := 0 To SourceLibCount - 1 Do
    Begin
        If StopBatch Then Break;

        SrcFileName := SourceLibName(Idx);
        If SrcFileName = '' Then Continue;

        SrcPath := LibDir + SrcFileName;
        If Not FileExists(SrcPath) Then
        Begin
            LogMsg('[source missing] ' + SrcFileName + ' - skipped');
            Continue;
        End;

        SrcLib := OpenLib(SrcPath, SrcDoc);
        If SrcLib = Nil Then
        Begin
            LogMsg('[open source failed] ' + SrcFileName);
            Continue;
        End;

        LogMsg('--- source opened: ' + SrcFileName + ' ---');

        Iter := SrcLib.LibraryIterator_Create;
        If Iter = Nil Then
        Begin
            LogMsg('[iterator nil] ' + SrcFileName);
            Continue;
        End;

        Try
            Comp := Iter.FirstPCBObject;
            While Comp <> Nil Do
            Begin
                If (MAX_PER_RUN > 0) And (GProcessed >= MAX_PER_RUN) Then
                Begin
                    LogMsg('[reached MAX_PER_RUN=' + IntToStr(MAX_PER_RUN) + '] batch stopped, run again to continue.');
                    StopBatch := True;
                    Break;
                End;

                RawName     := Comp.Name;
                NewName     := CleanName(RawName);
                PadCount    := CountPads(Comp);
                IsZeroPad   := (PadCount = 0);
                IsDuplicate := (Pos('DUPLICATE', NewName) > 0);

                If IsZeroPad Then
                Begin
                    TgtIdx := 10;
                    Inc(GZeroPads);
                    LogMsg('  [0-PAD]   -> 11-ARCHIVE: ' + RawName + ' ==> ' + NewName);
                End
                Else If IsDuplicate Then
                Begin
                    TgtIdx := 10;
                    LogMsg('  [DUPLICATE] -> 11-ARCHIVE: ' + RawName + ' ==> ' + NewName);
                End
                Else
                Begin
                    TgtIdx := FindTargetIndex(NewName);
                    If TgtIdx < 0 Then
                    Begin
                        TgtIdx := 9;
                        Inc(GUnmatched);
                        LogMsg('  [unmatched] -> 10-MISC-TEMP: ' + RawName + ' ==> ' + NewName);
                    End;
                End;

                TgtFileName := TargetLibName(TgtIdx);
                TgtPath     := LibDir + TgtFileName;

                If Not FileExists(TgtPath) Then
                Begin
                    LogMsg('  [target missing] ' + TgtFileName + ' - skipped ' + RawName);
                    Inc(GSkipped);
                    Comp := Iter.NextPCBObject;
                    Continue;
                End;

                If LastTgtName <> TgtFileName Then
                Begin
                    If (Not DRY_RUN) And (LastTgtDoc <> Nil) Then
                        LastTgtDoc.DoFileSave('PCB Library File');

                    TgtLib := OpenLib(TgtPath, TgtDoc);
                    If TgtLib = Nil Then
                    Begin
                        LogMsg('  [open target failed] ' + TgtFileName);
                        LastTgtName := '';
                        LastTgtDoc  := Nil;
                        Inc(GSkipped);
                        Comp := Iter.NextPCBObject;
                        Continue;
                    End;

                    LastTgtName := TgtFileName;
                    LastTgtDoc  := TgtDoc;
                End;

                Inc(GProcessed);

                If ExistsInTarget(TgtLib, NewName, RawName) Then
                Begin
                    LogMsg('  [exists, skipped] ' + NewName);
                    Inc(GSkipped);
                    Comp := Iter.NextPCBObject;
                    Continue;
                End;

                If DRY_RUN Then
                Begin
                    LogMsg('  [PLAN] ' + RawName + ' ==> ' + NewName + ' -> ' + TgtFileName);
                    Inc(GCopied);
                    Comp := Iter.NextPCBObject;
                    Continue;
                End;

                Clone := CloneFootprint(Comp, TgtLib);
                If Clone = Nil Then
                Begin
                    LogMsg('  [failed] ' + RawName + ' (CloneFootprint returned nil)');
                    Inc(GSkipped);
                    Comp := Iter.NextPCBObject;
                    Continue;
                End;

                Clone.Name := NewName;

                If Not TgtLib.RegisterComponent(Clone) Then
                Begin
                    LogMsg('  [failed] ' + NewName + ' (RegisterComponent refused)');
                    Inc(GSkipped);
                    Comp := Iter.NextPCBObject;
                    Continue;
                End;

                If LastTgtDoc <> Nil Then
                    LastTgtDoc.Modified := True;

                Inc(GCopied);
                LogMsg('  [COPY] ' + RawName + ' ==> ' + NewName + ' -> ' + TgtFileName);

                Comp := Iter.NextPCBObject;
            End;
        Finally
            SrcLib.LibraryIterator_Destroy(Iter);
        End;
    End;

    If (Not DRY_RUN) And (LastTgtDoc <> Nil) Then
        LastTgtDoc.DoFileSave('PCB Library File');

    LogMsg('========================================================');
    LogMsg('Summary: processed ' + IntToStr(GProcessed) +
           ' | copied ' + IntToStr(GCopied) +
           ' | skipped ' + IntToStr(GSkipped) +
           ' | zero-pad ' + IntToStr(GZeroPads) +
           ' | unmatched ' + IntToStr(GUnmatched));
    LogMsg('========================================================');

    ShowMessage('Done. processed=' + IntToStr(GProcessed) +
                ' copied=' + IntToStr(GCopied) +
                ' skipped=' + IntToStr(GSkipped) +
                ' zeroPad=' + IntToStr(GZeroPads) +
                ' unmatched=' + IntToStr(GUnmatched) + #13#10 +
                'Log: ' + LogFile);
End;

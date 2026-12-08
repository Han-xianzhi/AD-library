//==============================================================================
//  RunClassify.pas  -  Altium Designer 21 DelphiScript  (pure ASCII)
//
//  Copies PCB footprints from source libraries into the
//  11 target libraries, classifying and renaming by naming rules.
//
//  Key points:
//    * Copy only, never delete. Source footprints are left untouched.
//    * DRY_RUN = False: copies footprints into target libraries and marks modified.
//    * MAX_PER_RUN = 300: batch limit to avoid AD21 freezing on huge runs.
//    * Routing:
//        - pad count = 0        -> 11-ARCHIVE.PcbLib  (ZERO-PAD)
//        - name has "duplicate" -> 11-ARCHIVE.PcbLib
//        - no rule matched      -> 10-MISC-TEMP.PcbLib (logged)
//
//  Entry point: RunClassify
//  Log: text file RunClassify-log.txt next to the libraries; final ShowMessage.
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
//  Safe replace-all without set literal [rfReplaceAll] (avoids AD21 variant bug).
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
//  The 11 target library file names (already created).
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

//------------------------------------------------------------------------------
//  Uppercase.
//------------------------------------------------------------------------------
Function Up(S : String) : String;
Begin
    Result := UpperCase(S);
End;

//------------------------------------------------------------------------------
//  Name cleaning: uppercase; turn '*', '_', ' ' into '-'; fix known typos.
//------------------------------------------------------------------------------
Function CleanName(S : String) : String;
Var
    R : String;
Begin
    R := Up(S);
    R := ReplaceAllStr(R, 'TQPF80',  'TQFP-80');
    R := ReplaceAllStr(R, 'TQPF',    'TQFP');
    R := ReplaceAllStr(R, 'MX 1.25', 'MX1.25');
    R := ReplaceAllStr(R, '*', '-');
    R := ReplaceAllStr(R, '_', '-');
    R := ReplaceAllStr(R, ' ', '-');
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
//  Rule match: return target index 0..10, or -1 = unmatched (-> 10-MISC-TEMP).
//------------------------------------------------------------------------------
Function FindTargetIndex(NameU : String) : Integer;
Begin
    If Pos('DUPLICATE', NameU) > 0 Then Begin Result := 10; Exit; End;

    // 03 IC GENERAL
    If (Pos('BGA',NameU)=1) Or (Pos('FBGA',NameU)=1) Or (Pos('LGA',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('IC-',NameU)=1) Or (Pos('MCU-',NameU)=1) Or (Pos('CPU-',NameU)=1) Or (Pos('MOD-',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('LDO-',NameU)=1) Or (Pos('DCDC-',NameU)=1) Or (Pos('DCUP-',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('SOP',NameU)=1) Or (Pos('SO-',NameU)=1) Or (Pos('SO8',NameU)=1) Or (Pos('SO16',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('MSOP',NameU)=1) Or (Pos('SSOP',NameU)=1) Or (Pos('TSSOP',NameU)=1) Or (Pos('PSOP',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('QFN',NameU)=1) Or (Pos('WQFN',NameU)=1) Or (Pos('WSON',NameU)=1) Or (Pos('USON',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('QFP',NameU)=1) Or (Pos('EQFP',NameU)=1) Or (Pos('TQFP',NameU)=1) Or (Pos('LQFP',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('DFN',NameU)=1) Or (Pos('TDFN',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('DDR3',NameU)=1) Or (Pos('QUAD',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('APX',NameU)=1) Or (Pos('MAX232',NameU)=1) Or (Pos('CS86',NameU)=1) Or (Pos('STC8',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('ESP32',NameU)=1) Or (Pos('W25Q',NameU)=1) Or (Pos('MP1584',NameU)=1) Or (Pos('MP4462',NameU)=1) Then Begin Result:=2; Exit; End;
    If (Pos('SX1308',NameU)=1) Or (Pos('SGM89',NameU)=1) Or (Pos('SSS16',NameU)=1) Or (Pos('RD05',NameU)=1) Then Begin Result:=2; Exit; End;
    If Pos('NUP51',NameU)=1 Then Begin Result:=2; Exit; End;

    // 01 POWER PASSIVE
    If (Pos('R-',NameU)=1) Or (Pos('R0',NameU)=1) Or (Pos('R1',NameU)=1) Or (Pos('R2',NameU)=1) Then Begin Result:=0; Exit; End;
    If (Pos('C-',NameU)=1) Or (Pos('C0',NameU)=1) Or (Pos('C1',NameU)=1) Or (Pos('C3',NameU)=1) Or (Pos('C47',NameU)=1) Then Begin Result:=0; Exit; End;
    If (Pos('L-',NameU)=1) Or (Pos('L0',NameU)=1) Or (Pos('L1',NameU)=1) Or (Pos('L2',NameU)=1) Or (Pos('L7',NameU)=1) Then Begin Result:=0; Exit; End;
    If (Pos('0402-',NameU)=1) Or (Pos('0603-',NameU)=1) Or (Pos('0805-',NameU)=1) Or (Pos('1206-',NameU)=1) Then Begin Result:=0; Exit; End;
    If (Pos('0402_',NameU)=1) Or (Pos('0603_',NameU)=1) Or (Pos('0805_',NameU)=1) Or (Pos('1206_',NameU)=1) Then Begin Result:=0; Exit; End;
    If (Pos('RP',NameU)=1) Or (Pos('TANT',NameU)=1) Or (Pos('CAP',NameU)=1) Or (Pos('IND',NameU)=1) Or (Pos('RES',NameU)=1) Then Begin Result:=0; Exit; End;
    If (Pos('FB',NameU)=1) Or (Pos('NR60',NameU)=1) Or (Pos('AXIAL',NameU)=1) Then Begin Result:=0; Exit; End;

    // 02 DISCRETE SEMI
    If (Pos('D-',NameU)=1) Or (Pos('DO-',NameU)=1) Or (Pos('SOD',NameU)=1) Then Begin Result:=1; Exit; End;
    If (Pos('SOT',NameU)=1) Or (Pos('TSOT',NameU)=1) Then Begin Result:=1; Exit; End;
    If (Pos('SC-',NameU)=1) Or (Pos('SC7',NameU)=1) Or (Pos('SC8',NameU)=1) Then Begin Result:=1; Exit; End;
    If (Pos('TO-',NameU)=1) Or (Pos('TVS',NameU)=1) Or (Pos('ESD',NameU)=1) Or (Pos('GDT',NameU)=1) Then Begin Result:=1; Exit; End;
    If (Pos('SMB',NameU)=1) Or (Pos('SMC',NameU)=1) Then Begin Result:=1; Exit; End;
    If (Pos('M7',NameU)=1) Or (Pos('D1206',NameU)=1) Or (Pos('M4S',NameU)=1) Then Begin Result:=1; Exit; End;

    // 04 CONN INTERNAL
    If (Pos('HDR',NameU)=1) Or (Pos('IDC',NameU)=1) Or (Pos('FI-SMD',NameU)=1) Then Begin Result:=3; Exit; End;
    If (Pos('PH',NameU)=1) Or (Pos('XH',NameU)=1) Or (Pos('VH',NameU)=1) Or (Pos('MX',NameU)=1) Then Begin Result:=3; Exit; End;
    If (Pos('FPC',NameU)=1) Or (Pos('FFC',NameU)=1) Then Begin Result:=3; Exit; End;
    If (Pos('CON',NameU)=1) Or (Pos('PIN-',NameU)=1) Then Begin Result:=3; Exit; End;
    If (Pos('PIC',NameU)=1) Or (Pos('PLC',NameU)=1) Or (Pos('SIP',NameU)=1) Or (Pos('DIP',NameU)=1) Then Begin Result:=3; Exit; End;
    If (Pos('JUMPER',NameU)=1) Or (Pos('2EDG',NameU)=1) Or (Pos('EDG',NameU)=1) Then Begin Result:=3; Exit; End;
    If (Pos('2.54X',NameU)=1) Or (Pos('3.96-',NameU)=1) Or (Pos('3.96_',NameU)=1) Then Begin Result:=3; Exit; End;

    // 05 CONN IO
    If (Pos('USB',NameU)=1) Or (Pos('TYPE-C',NameU)=1) Or (Pos('MICRO',NameU)=1) Then Begin Result:=4; Exit; End;
    If (Pos('RJ45',NameU)=1) Or (Pos('HR911',NameU)=1) Or (Pos('HY951',NameU)=1) Then Begin Result:=4; Exit; End;
    If Pos('HDMI',NameU)=1 Then Begin Result:=4; Exit; End;
    If (Pos('SIM',NameU)=1) Or (Pos('TF',NameU)=1) Or (Pos('TFCARD',NameU)=1) Or (Pos('MICROSD',NameU)=1) Then Begin Result:=4; Exit; End;
    If (Pos('DC-',NameU)=1) Or (Pos('DC0',NameU)=1) Or (Pos('DC00',NameU)=1) Or (Pos('DC-JACK',NameU)=1) Then Begin Result:=4; Exit; End;
    If (Pos('DB9',NameU)=1) Or (Pos('AUDIO',NameU)=1) Or (Pos('AV4',NameU)=1) Or (Pos('PJ-',NameU)=1) Then Begin Result:=4; Exit; End;
    If Pos('M.2',NameU)=1 Then Begin Result:=4; Exit; End;

    // 06 OPTO SENSOR
    If (Pos('LED',NameU)=1) Or (Pos('2835',NameU)=1) Or (Pos('3528',NameU)=1) Then Begin Result:=5; Exit; End;
    If (Pos('1010-LED',NameU)=1) Or (Pos('SMD2025',NameU)=1) Or (Pos('1.14',NameU)=1) Then Begin Result:=5; Exit; End;
    If (Pos('LCD',NameU)=1) Or (Pos('BMP280',NameU)=1) Or (Pos('MIC-',NameU)=1) Then Begin Result:=5; Exit; End;
    If Pos('OPTO',NameU)>0 Then Begin Result:=5; Exit; End;
    If (Pos('TLP',NameU)=1) Or (Pos('PC817',NameU)=1) Or (Pos('EL817',NameU)=1) Then Begin Result:=5; Exit; End;
    If Pos('IF-2928',NameU)=1 Then Begin Result:=5; Exit; End;

    // 07 RF CLOCK
    If (Pos('XTAL',NameU)=1) Or (Pos('Y-',NameU)=1) Or (Pos('Y_',NameU)=1) Then Begin Result:=6; Exit; End;
    If (Pos('CRYSTAL',NameU)=1) Or (Pos('CR1220',NameU)=1) Or (Pos('32.768K',NameU)=1) Then Begin Result:=6; Exit; End;
    If (Pos('HC-49',NameU)=1) Or (Pos('HC_49',NameU)=1) Or (Pos('OSC',NameU)=1) Then Begin Result:=6; Exit; End;
    If (Pos('3225',NameU)=1) Or (Pos('3215',NameU)=1) Or (Pos('2520',NameU)=1) Or (Pos('X3225',NameU)=1) Then Begin Result:=6; Exit; End;
    If (Pos('SMA',NameU)=1) Or (Pos('IPEX',NameU)=1) Or (Pos('ANT',NameU)=1) Or (Pos('GSM_ANT',NameU)=1) Then Begin Result:=6; Exit; End;
    If (Pos('FC-135',NameU)=1) Or (Pos('FCU760',NameU)=1) Then Begin Result:=6; Exit; End;
    If (Pos('TRAN',NameU)=1) Or (Pos('XFMR',NameU)=1) Or (Pos('SDCW',NameU)=1) Then Begin Result:=6; Exit; End;

    // 08 ELECTRO MECH
    If (Pos('KEY',NameU)=1) Or (Pos('SW-',NameU)=1) Or (Pos('BUZZ',NameU)=1) Then Begin Result:=7; Exit; End;
    If (Pos('RELAY',NameU)=1) Or (Pos('FUSE',NameU)=1) Or (Pos('F-',NameU)=1) Or (Pos('KSD',NameU)=1) Then Begin Result:=7; Exit; End;
    If (Pos('VR5',NameU)=1) Or (Pos('RW9',NameU)=1) Or (Pos('RW3',NameU)=1) Or (Pos('R3296',NameU)=1) Then Begin Result:=7; Exit; End;
    If (Pos('RAC',NameU)=1) Or (Pos('EC11',NameU)=1) Or (Pos('PJ325',NameU)=1) Or (Pos('PTD902',NameU)=1) Then Begin Result:=7; Exit; End;
    If (Pos('CD8',NameU)=1) Or (Pos('CD10',NameU)=1) Or (Pos('CB5',NameU)=1) Or (Pos('CDF',NameU)=1) Then Begin Result:=7; Exit; End;
    If (Pos('CAP4',NameU)=1) Or (Pos('CAP5',NameU)=1) Or (Pos('CAP6',NameU)=1) Or (Pos('CAP8',NameU)=1) Or (Pos('CAP10',NameU)=1) Then Begin Result:=7; Exit; End;
    If Pos('220V',NameU)=1 Then Begin Result:=7; Exit; End;

    // 09 MECH FIDUCIAL
    If (Pos('HOLE',NameU)=1) Or (Pos('MARK',NameU)=1) Or (Pos('TEST',NameU)=1) Then Begin Result:=8; Exit; End;
    If (Pos('TP',NameU)=1) Or (Pos('KONG',NameU)=1) Or (Pos('T-',NameU)=1) Then Begin Result:=8; Exit; End;

    Result := -1;
End;

//------------------------------------------------------------------------------
//  Open a library and return library object, or Nil on failure.
//------------------------------------------------------------------------------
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

//------------------------------------------------------------------------------
//  Clone a footprint safely across libraries.
//------------------------------------------------------------------------------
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

//------------------------------------------------------------------------------
//  Main entry.
//------------------------------------------------------------------------------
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

    NameU       : String;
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
    DRY_RUN     := False;       // False = copy footprints and mark modified
    WRITE_LOG   := True;        // write text log
    MAX_PER_RUN := 0;         // batch limit (0 = unlimited)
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

                NameU       := Up(Comp.Name);
                PadCount    := CountPads(Comp);
                IsZeroPad   := (PadCount = 0);
                IsDuplicate := (Pos('DUPLICATE', NameU) > 0);

                If IsZeroPad Then
                Begin
                    TgtIdx := 10;
                    NewName := CleanName(Comp.Name);
                    Inc(GZeroPads);
                    LogMsg('  [0-PAD]   -> 11-ARCHIVE: ' + Comp.Name);
                End
                Else If IsDuplicate Then
                Begin
                    TgtIdx := 10;
                    NewName := CleanName(Comp.Name);
                    LogMsg('  [DUPLICATE] -> 11-ARCHIVE: ' + Comp.Name);
                End
                Else
                Begin
                    TgtIdx := FindTargetIndex(NameU);
                    If TgtIdx < 0 Then
                    Begin
                        TgtIdx := 9;
                        Inc(GUnmatched);
                        LogMsg('  [unmatched] -> 10-MISC-TEMP: ' + Comp.Name);
                    End;
                    NewName := CleanName(Comp.Name);
                End;

                TgtFileName := TargetLibName(TgtIdx);
                TgtPath     := LibDir + TgtFileName;

                If Not FileExists(TgtPath) Then
                Begin
                    LogMsg('  [target missing] ' + TgtFileName + ' - skipped ' + Comp.Name);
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

                If TgtLib.GetComponentByName(NewName) <> Nil Then
                Begin
                    LogMsg('  [exists, skipped] ' + NewName);
                    Inc(GSkipped);
                    Comp := Iter.NextPCBObject;
                    Continue;
                End;

                If DRY_RUN Then
                Begin
                    LogMsg('  [PLAN] ' + Comp.Name + ' ==> ' + NewName + ' -> ' + TgtFileName);
                    Inc(GCopied);
                    Comp := Iter.NextPCBObject;
                    Continue;
                End;

                Clone := CloneFootprint(Comp, TgtLib);
                If Clone = Nil Then
                Begin
                    LogMsg('  [failed] ' + Comp.Name + ' (CloneFootprint returned nil)');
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
                LogMsg('  [COPY] ' + Comp.Name + ' ==> ' + NewName + ' -> ' + TgtFileName);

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

//==============================================================================
//  AD 封装库批量搬库脚本（DelphiScript）
//  用途：按 migration-mapping.txt 的映射，把旧库封装复制/重命名到 11 个编号新库。
//
//  运行：DXP -> Run Script -> 选择本脚本 -> 运行 MigrateLibraries
//
//  前置：
//    1) 11 个目标库(01-…-11-….PcbLib)已存在于 LIB_DIR（由 Create_Libraries 创建）；
//    2) 本脚本与 migration-mapping.txt 放同一目录。
//
//  安全：
//     - DRY_RUN=True（默认）只预演写日志，不落库；确认后改 False 再跑。
//     - 源库只读打开、不改动；目标库保存由脚本显式 DoFileSave。
//     - 「合并去重」行(SKIP)不拷贝，只留主记录。
//     - 0 焊盘 / duplicate / IC-APX9351 归 11-ARCHIVE，按原名拷入不重命名。
//     - 全部动作写 <脚本目录>\migration-log.txt。
//==============================================================================

Var
    DRY_RUN : Boolean;

Procedure MigrateLibraries;
Var
    Dir        : String;
    MapFile    : String;
    LogFile    : String;
    LibDir     : String;

    Map        : TStringList;
    Log        : TStringList;
    Parts      : TStringList;

    i          : Integer;
    Line       : String;

    TargetLib  : String;   // 目标库文件名（仅文件名）
    SourceOld  : String;
    SourceCanon: String;   // 源库真实文件名
    FpName     : String;
    NewName    : String;
    Action     : String;

    TargetPath : String;   // 目标库完整路径

    SrcDoc     : IServerDocument;
    DstDoc     : IServerDocument;
    SrcLib     : IPCB_Library;
    DstLib     : IPCB_Library;

    Comp       : IPCB_LibComponent;
    Clone      : IPCB_LibComponent;

    TotalRows, Copied, Skipped, Missing, Failed : Integer;
    CurTgt     : String;
    TgtOpened  : Boolean;
Begin
    DRY_RUN := True;   // <<<<<< 预演开关：确认无误后改为 False 再运行 ====

    Dir     := ExtractFilePath(GetCurrentScriptFullPath);
    LibDir  := 'D:\Work\AD-library\';   // 11 个目标库所在目录
    MapFile := Dir + 'migration-mapping.txt';
    LogFile := Dir + 'migration-log.txt';

    If Not FileExists(MapFile) Then
    Begin
        ShowMessage('找不到映射文件：' + MapFile);
        Exit;
    End;

    Map   := TStringList.Create;
    Log   := TStringList.Create;
    Parts := TStringList.Create;

    Log.Add('======================================================');
    Log.Add('AD 搬库日志  ' + DateTimeToStr(Now));
    If DRY_RUN Then
        Log.Add('【预演模式 DRY_RUN】仅记录，不真正落库。')
    Else
        Log.Add('【真实执行】将复制并保存到目标库。');
    Log.Add('映射文件：' + MapFile);
    Log.Add('目标目录：' + LibDir);
    Log.Add('======================================================');

    Try
        Map.LoadFromFile(MapFile);

        TotalRows := 0; Copied := 0; Skipped := 0; Missing := 0; Failed := 0;
        CurTgt   := '';
        TgtOpened:= False;
        DstDoc   := Nil;
        DstLib   := Nil;

        For i := 0 To Map.Count - 1 Do
        Begin
            Line := Trim(Map.Strings[i]);
            If Line = '' Then Continue;
            If Copy(Line, 1, 1) = '#' Then Continue;

            Parts.Delimiter       := #9;
            Parts.StrictDelimiter := True;
            Parts.DelimitedText   := Line;

            If Parts.Count < 6 Then Continue;

            TargetLib   := Parts.Strings[0];
            SourceOld   := Parts.Strings[1];
            SourceCanon := Parts.Strings[2];
            FpName      := Parts.Strings[3];
            NewName     := Parts.Strings[4];
            Action      := Parts.Strings[5];

            Inc(TotalRows);

            // ---- SKIP：合并去重的重复副本 ----
            If Action = 'SKIP' Then
            Begin
                Inc(Skipped);
                Log.Add('[SKIP  ] ' + TargetLib + ' <- ' + SourceOld + ' :: ' + FpName);
                Continue;
            End;

            // ---- 源文件存在性 ----
            If Not FileExists(LibDir + SourceCanon) And Not FileExists(SourceCanon) Then
            Begin
                Inc(Missing);
                Log.Add('[MISS  ] ' + TargetLib + ' <- ' + SourceCanon + ' :: ' + FpName + '  （源库文件不存在！）');
                Continue;
            End;

            // ---- 打开/切换目标库 ----
            If TargetLib <> CurTgt Then
            Begin
                If TgtOpened And (DstDoc <> Nil) Then
                Begin
                    If Not DRY_RUN Then
                        DstDoc.DoFileSave('PCB Library File');
                End;

                CurTgt    := TargetLib;
                TargetPath:= LibDir + TargetLib;
                TgtOpened := False;
                DstLib    := Nil;
                DstDoc    := Nil;

                If FileExists(TargetPath) Then
                Begin
                    DstDoc := Client.OpenDocument('PCBLIB', TargetPath);
                    If DstDoc <> Nil Then
                    Begin
                        DstLib := DstDoc.GetPCB_Library;
                        If DstLib <> Nil Then TgtOpened := True;
                    End;
                End;

                If Not TgtOpened Then
                    Log.Add('[ERR   ] 无法打开目标库：' + TargetPath);
            End;

            If Not TgtOpened Then
            Begin
                Inc(Failed);
                Continue;
            End;

            // ---- 打开源库并取封装 ----
            SrcLib := PCBServer.GetPCBLibraryByPath(SourceCanon);
            If SrcLib = Nil Then
            Begin
                If FileExists(LibDir + SourceCanon) Then
                    SrcDoc := Client.OpenDocument('PCBLIB', LibDir + SourceCanon)
                Else
                    SrcDoc := Client.OpenDocument('PCBLIB', SourceCanon);
                If SrcDoc <> Nil Then
                    SrcLib := SrcDoc.GetPCB_Library;
            End;

            If SrcLib = Nil Then
            Begin
                Inc(Failed);
                Log.Add('[FAIL  ] ' + TargetLib + ' <- ' + SourceCanon + ' :: ' + FpName + '  （无法打开源库）');
                Continue;
            End;

            Comp := SrcLib.GetComponentByName(FpName);
            If Comp = Nil Then
            Begin
                Inc(Failed);
                Log.Add('[FAIL  ] ' + TargetLib + ' <- ' + SourceCanon + ' :: ' + FpName + '  （源库无此封装）');
                Continue;
            End;

            // ---- 目标库重名检查 ----
            If DstLib.GetComponentByName(NewName) <> Nil Then
            Begin
                Inc(Skipped);
                Log.Add('[SKIP  ] ' + TargetLib + ' :: ' + NewName + ' 已存在（防覆盖跳过）');
                Continue;
            End;

            // ---- DRY_RUN 只记录 ----
            If DRY_RUN Then
            Begin
                Inc(Copied);
                Log.Add('[PLAN  ] ' + TargetLib + ' <- ' + SourceOld + ' :: ' + FpName + '  ==>  ' + NewName + '  [' + Action + ']');
                Continue;
            End;

            // ---- 真实深拷贝 + 改名 + 注册 ----
            Clone := IPCB_LibComponent(Comp.ReplicateWithChildren);
            If Clone = Nil Then
            Begin
                Inc(Failed);
                Log.Add('[FAIL  ] ' + TargetLib + ' :: ' + FpName + '  （ReplicateWithChildren 返回空）');
                Continue;
            End;

            Clone.Pattern := NewName;
            Clone.Board   := DstLib.Board;

            If Not DstLib.RegisterComponent(Clone) Then
            Begin
                Inc(Failed);
                Log.Add('[FAIL  ] ' + TargetLib + ' :: ' + NewName + '  （RegisterComponent 被拒绝）');
                Continue;
            End;

            Inc(Copied);
            Log.Add('[COPY  ] ' + TargetLib + ' <- ' + SourceOld + ' :: ' + FpName + '  ==>  ' + NewName + '  [' + Action + ']');
        End;

        // ---- 收尾保存目标库 ----
        If TgtOpened And (DstDoc <> Nil) Then
        Begin
            If Not DRY_RUN Then
                DstDoc.DoFileSave('PCB Library File');
        End;

        Log.Add('======================================================');
        Log.Add('总计行数   : ' + IntToStr(TotalRows));
        Log.Add('已拷贝     : ' + IntToStr(Copied));
        Log.Add('跳过(去重) : ' + IntToStr(Skipped));
        Log.Add('源库缺失   : ' + IntToStr(Missing));
        Log.Add('失败       : ' + IntToStr(Failed));
        Log.Add('======================================================');
        If DRY_RUN Then
            Log.Add('（预演模式）确认后把 DRY_RUN 改为 False 再运行。');

        Log.SaveToFile(LogFile);

        ShowMessage('完成。日志：' + LogFile + Chr(13) +
                    '拷贝=' + IntToStr(Copied) + ' 跳过=' + IntToStr(Skipped) +
                    ' 缺失=' + IntToStr(Missing) + ' 失败=' + IntToStr(Failed));
    Finally
        Parts.Free;
        Map.Free;
        Log.Free;
    End;
End;

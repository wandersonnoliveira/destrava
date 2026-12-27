' Limpeza automatica. So acorda o PowerShell quando chega o dia.
On Error Resume Next
Set f = CreateObject("Scripting.FileSystemObject")
p = f.GetParentFolderName(WScript.ScriptFullName)
n = 7
If f.FileExists(p & "\frequencia.txt") Then n = CInt(f.OpenTextFile(p & "\frequencia.txt").ReadLine)
If n = 0 Then WScript.Quit
If f.FileExists(p & "\ultima_limpeza.txt") Then
 t = f.OpenTextFile(p & "\ultima_limpeza.txt").ReadLine
 d = DateSerial(CInt(Mid(t,1,4)), CInt(Mid(t,6,2)), CInt(Mid(t,9,2)))
 If Err.Number = 0 And DateDiff("d", d, Date) >= 0 And DateDiff("d", d, Date) < n Then WScript.Quit
 Err.Clear
End If
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & p & "\turbo.ps1"" -Automatico", 0, True

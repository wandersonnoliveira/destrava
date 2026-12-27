' Abre o Turbo PC (o Windows pergunta uma vez)
p = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
CreateObject("Shell.Application").ShellExecute "powershell.exe", "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & p & "\turbo.ps1""", "", "runas", 0

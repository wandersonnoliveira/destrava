@echo off
set "TPC=%~dp0instalar.ps1"
if not exist "%TPC%" (echo Extraia o ZIP inteiro antes: botao direito no arquivo, Extrair tudo. & pause & exit /b 1)
powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ' + [char]34 + $env:TPC + [char]34 + ' -Remover')"

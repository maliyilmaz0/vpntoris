// OpenConnect invokes Windows Script Host. Only run the bundled interface helper.
var shell = new ActiveXObject("WScript.Shell");
var folder = new ActiveXObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName);
WScript.Quit(shell.Run('"' + folder + '\\vpntoris-vpnc-script.exe"', 0, true));

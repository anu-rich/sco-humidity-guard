Include %occInclude

/// Image build step (see Dockerfile and docker/install.script). Runs once, while the image is built:
/// <ol>
/// <li>un-expires the predefined accounts' passwords: SCO Community Edition ships them expired, so
/// REST calls answer 401 until they are changed;</li>
/// <li>installs IPM (the image has none) from the community registry, pinned to one version, in
/// %SYS, and enables it in the application namespace. Installed straight into SC, as the IPM
/// installer does by default, IPM cannot load any module on this image: its classes are then mapped
/// into SC only, and the embedded SQL in them is compiled in a context where IPM's own tables do not
/// exist (SQLCODE -30), so every module.xml import ends in ERROR #5770;</li>
/// <li>loads this module with <code>zpm "load"</code>, which compiles it and runs its Activate step;
/// if IPM cannot be installed or the load fails, compiles the sources and runs the same Activate
/// step directly, with a warning that the module is not registered with IPM (the unit test
/// HGuard.Test.IPMTest then fails, so CI notices);</li>
/// <li>verifies the result and writes the marker file the Dockerfile checks.</li>
/// </ol>
/// It lives outside the application package so that loading the module never recompiles the code
/// that is running.
Class HGuardDocker.Installer
{

Parameter IPMVERSION = "0.10.10";

ClassMethod Run(root As %String) As %Status
{
	set root = ##class(%File).NormalizeDirectory(root), sc = $$$OK
	try {
		write !, "== Un-expire the predefined accounts' passwords", !
		$$$ThrowOnError(..UnexpirePasswords())

		write !, "== IPM ", ..#IPMVERSION, !
		set ipm = ..EnsureIPM()
		if ipm {
			write !, "== zpm ""load ", root, """", !
			set loaded = $classmethod("%IPM.Main", "Shell", "load "_root_" -v")
			if $$$ISERR(loaded) {
				write !, "zpm load failed: ", $system.Status.GetErrorText(loaded), !
				set ipm = 0
			}
		}
		if 'ipm {
			// The install still works without IPM, but say so loudly: the module is then not
			// registered with IPM, and the unit test IPMTest fails on it.
			do ..Warn("The module is NOT registered with IPM: compiling the sources directly instead (zpm ""list"" will not show it).")
			write !, "== Without IPM: compiling the sources directly and running the module's Activate step", !
			$$$ThrowOnError($system.OBJ.ImportDir(root_"src", "*.cls", "ck", .errors, 1))
			$$$ThrowOnError($classmethod("HGuard.Setup", "Activate", root))
		}

		write !, "== Finish the install outside its transaction", !
		$$$ThrowOnError($classmethod("HGuard.Setup", "FinishInstall", 1))
		write !, "== Verify", !
		$$$ThrowOnError($classmethod("HGuard.Setup", "Verify"))
		set registered = $classmethod("HGuard.Setup", "IPMState").registered
		write "IPM module registered: ", $select(registered:"yes", 1:"NO"), !
		set file = ##class(%Stream.FileCharacter).%New()
		do file.LinkToFile(root_".install-ok")
		do file.WriteLine("installed "_$zdatetime($horolog, 3)_" with "_$select(ipm:"IPM "_..#IPMVERSION, 1:"the direct fallback")_"; IPM module registered: "_$select(registered:"yes", 1:"NO"))
		$$$ThrowOnError(file.%Save())
		if 'registered do ..Warn("The module is NOT registered with IPM in this image. The application works, but zpm does not know it, and the unit test HGuard.Test.IPMTest and the API test of /health fail.")
		write !, "== Image build step finished", !
	} catch ex {
		set sc = ex.AsStatus()
		write !, "== Image build step FAILED: ", $system.Status.GetErrorText(sc), !
	}
	quit sc
}

/// A warning that stands out in the build log.
ClassMethod Warn(text As %String)
{
	set line = $translate($justify("", 78), " ", "!")
	write !, line, !, "WARNING: ", text, !, line, !
}

ClassMethod UnexpirePasswords() As %Status
{
	new $namespace
	set $namespace = "%SYS"
	set sc = ##class(Security.Users).UnExpireUserPasswords("*", .count)
	if $$$ISOK(sc) write "accounts updated: ", +$get(count), !
	quit sc
}

/// Install IPM in %SYS unless it is there, then enable it in this namespace.
/// Returns 1 when IPM is usable afterwards.
ClassMethod EnsureIPM() As %Boolean
{
	if ..IPMInstalled() {
		write "IPM already installed", !
	} else {
		do ..InstallIPM()
	}
	if '..IPMInstalled() {
		write "IPM usable: no", !
		quit 0
	}
	set sc = $classmethod("%IPM.Main", "Shell", "enable -community")
	write "IPM enabled in ", $namespace, ": ", $select($$$ISOK(sc):"yes", 1:"no, "_$system.Status.GetErrorText(sc)), !
	quit $$$ISOK(sc)
}

ClassMethod IPMInstalled() As %Boolean
{
	new $namespace
	set $namespace = "%SYS"
	quit ##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main")
}

/// Download the pinned IPM installer and run it in %SYS.
ClassMethod InstallIPM()
{
	set ssl = ..SSLConfiguration()
	new $namespace
	set $namespace = "%SYS"
	try {
		set request = ##class(%Net.HttpRequest).%New()
		set request.Server = "pm.community.intersystems.com"
		set request.Https = 1
		set request.SSLConfiguration = ssl
		set request.Timeout = 120
		set sc = request.Get("/packages/zpm/"_..#IPMVERSION_"/installer")
		if $$$ISERR(sc) || (request.HttpResponse.StatusCode '= 200) {
			write "IPM installer download failed: ", $select($$$ISERR(sc):$system.Status.GetErrorText(sc), 1:"HTTP "_request.HttpResponse.StatusCode), !
			quit
		}
		set sc = $system.OBJ.LoadStream(request.HttpResponse.Data, "c")
		write "IPM installer: ", $select($$$ISOK(sc):"OK", 1:$system.Status.GetErrorText(sc)), !
	} catch ex {
		write "IPM install failed: ", ex.DisplayString(), !
	}
}

/// A client TLS configuration in %SYS for the registry download.
ClassMethod SSLConfiguration() As %String
{
	new $namespace
	set $namespace = "%SYS"
	if ##class(Security.SSLConfigs).Exists("ISC.FeatureTracker.SSL.Config") quit "ISC.FeatureTracker.SSL.Config"
	if '##class(Security.SSLConfigs).Exists("HGuardClient") do ##class(Security.SSLConfigs).Create("HGuardClient")
	quit "HGuardClient"
}

}

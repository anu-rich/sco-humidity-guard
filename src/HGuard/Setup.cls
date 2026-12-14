Include %occInclude

/// Installation and runtime entry points of the application.
/// <ul>
/// <li><method>Activate</method>: run by IPM after the module is compiled (and by the Docker installer
/// if IPM cannot be installed). Copies the web, Python, KPI, dashboard and own data files, creates the
/// web application, enables Analytics on the namespace's CSP application, creates the TLS client
/// configuration, downloads the contest dataset from its setup repository (pinned commit, SHA-256 per
/// file) and loads it, loads the warehouse zones, builds the cubes, creates the shift lead's workflow
/// role and the default watches of the field-level audit trail, and schedules the as-of refresh task.
/// Running it again is harmless.</li>
/// <li><method>AfterStart</method>: run by the container each time it starts, once SCO's REST API
/// answers. Applies AS_OF_DATE, HUMIDITY_MODE and VISITORS, extends SCO's data model through the Data Model API
/// (custom objects HumidityReading and HumidityWindow, custom attributes), fills the custom attributes
/// from the own dataset (through the audit trail), compiles the classes that use the custom objects
/// (the DTL and the two humidity cubes), adds the hosts to the SCO production, runs the first humidity
/// poll (from the weather mock or, in live mode, the real services), deploys the Business KPIs and the
/// IRIS BI dashboard, has SCO's task open the first issue, then marks the container ready.</li>
/// <li><method>RunTests</method>: the ObjectScript unit tests, for people and CI.</li>
/// <li><method>Verify</method>: checks an installation, one line per check.</li>
/// </ul>
Class HGuard.Setup
{

Parameter APPNAME = "sco-humidity-guard";

Parameter VERSION = "1.3.0";

/// The web application with the status page (/ui/) and the REST API (/api/v1/).
Parameter WEBAPP = "/hguard";

/// Written when AfterStart has finished; the container healthcheck looks for it.
Parameter READYFILE = "/tmp/hguard-ready";

/// TLS client configuration (in %SYS) used by the HTTP operations for Open-Meteo and the NWS.
Parameter TLSCONFIG = "HGuardClient";

/// The site whose humidity is watched: CrunchCo Distribution Center, Harrisburg PA.
Parameter SITE = "LOC-WARE-001";

/// Folder holding the installed web, python, kpi and data files: &lt;mgr&gt;/hguard/.
ClassMethod Home() As %String
{
	quit ##class(%File).NormalizeDirectory("hguard", $system.Util.ManagerDirectory())
}

/// IPM Activate step. <var>root</var> is the module's source folder (IPM passes ${root}).
ClassMethod Activate(root As %String = "", verbose As %Boolean = 1) As %Status
{
	set sc = $$$OK
	try {
		if root = "" set root = $get(^HGuard.Config("root"))
		if root = "" $$$ThrowStatus($$$ERROR($$$GeneralError, "Module source folder not given"))
		set root = ##class(%File).NormalizeDirectory(root)
		set ^HGuard.Config("root") = root
		if $get(^HGuard.Config("asOf")) = "" set ^HGuard.Config("asOf") = ##class(HGuard.AsOf).#DEFAULT
		do ..Step("Files copied to "_..Home(), ..CopyFiles(root), verbose)
		do ..Step("Web application "_..#WEBAPP, ..WebApplication(), verbose)
		do ..Step("Analytics enabled on /csp/"_$zconvert($namespace, "L"), ..EnableAnalytics(), verbose)
		do ..Step("TLS client configuration "_..#TLSCONFIG, ..TLSConfiguration(), verbose)
		set loadedNow = 0
		if verbose write "Transaction level: ", $tlevel, !
		do ..Step("Contest dataset downloaded and checked (data/contest/dataset.json)", ##class(HGuard.Data.Download).Run(, verbose), verbose)
		do ..Step("Contest dataset", ##class(HGuard.Data.Loader).Load(, .loadedNow, verbose), verbose)
		if loadedNow && $tlevel {
			// zpm "load" runs this step inside a transaction. SCO's per-minute task synchronises SCO's
			// cubes over the new, uncommitted rows and can hold a cube lock until they are committed,
			// so SCO's cubes are built by FinishInstall, after the commit.
			set ^HGuard.Config("scoCubes") = "pending"
			if verbose write "SCO built-in cubes: built after the install is committed (FinishInstall)", !
		} elseif loadedNow {
			do ..Step("SCO built-in cubes", ..BuildSCOCubes(), verbose)
		}
		do ..Step("As-of cubes built for "_##class(HGuard.AsOf).Date(), ##class(HGuard.AsOf).Refresh(1), verbose)
		do ..Step("Daily as-of refresh task", ..ScheduleTask(), verbose)
		do ..Step("Warehouse zones (data/own/zones.csv)", ##class(HGuard.Zone.Zone).Load(), verbose)
		do ..Step("Workflow role "_##class(HGuard.SCO.Workflow).#ROLE, ##class(HGuard.SCO.Workflow).EnsureRole(), verbose)
		do ..Step("Field-level audit trail: default watches", ##class(HGuard.Audit.Watch).EnsureDefaults(), verbose)
		if $get(^HGuard.Config("humidity", "mode")) = "" set ^HGuard.Config("humidity", "mode") = "replay"
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// The part of the install that must run outside IPM's transaction: SCO's built-in cubes, when the
/// dataset was loaded inside zpm "load" (see <method>Activate</method>). The image build calls it
/// after zpm "load" returns, and the container start hook calls it again in case it did not finish.
/// Running it again is harmless.
ClassMethod FinishInstall(verbose As %Boolean = 1) As %Status
{
	if $get(^HGuard.Config("scoCubes")) '= "pending" quit $$$OK
	set sc = ..BuildSCOCubes()
	if verbose write "SCO built-in cubes: ", $select($$$ISOK(sc):"OK", 1:"FAILED "_$system.Status.GetErrorText(sc)), !
	if $$$ISOK(sc) kill ^HGuard.Config("scoCubes")
	quit sc
}

/// Whether IPM is installed and this module is registered with it: {installed, registered}.
ClassMethod IPMState() As %DynamicObject
{
	set (installed, registered) = 0
	try {
		set ns = $namespace
		new $namespace
		set $namespace = "%SYS"
		set installed = ##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main")
		set $namespace = ns
		if installed set registered = +$classmethod("%IPM.Storage.Module", "NameExists", ..#APPNAME)
	} catch {
	}
	set state = {}
	do state.%Set("installed", installed, "boolean")
	do state.%Set("registered", registered, "boolean")
	quit state
}

/// Container start hook (docker/after-start.sh). Output goes to /tmp/hguard-after-start.log.
ClassMethod AfterStart() As %Status
{
	set sc = $$$OK, t0 = $zhorolog
	kill ^HGuard.State("ready")
	try {
		write "After start, ", $zdatetime($horolog, 3), !
		set env = $zstrip($system.Util.GetEnviron("AS_OF_DATE"), "<>W")
		if env '= "" {
			if ##class(HGuard.AsOf).Resolve(env) = "" {
				write "AS_OF_DATE '", env, "' is neither YYYY-MM-DD nor 'today'; keeping ", ##class(HGuard.AsOf).Setting(), !
			} else {
				set ^HGuard.Config("asOf") = $zconvert(env, "L")
			}
		}
		set rebuilt = ""
		do ..Step("As-of date "_##class(HGuard.AsOf).Date()_" (setting: "_##class(HGuard.AsOf).Setting()_")", ##class(HGuard.AsOf).Refresh(0, .rebuilt), 1)
		if rebuilt '= "" write "  rebuilt cubes: ", rebuilt, !
		set version = ""
		do ..Step("Install finished", ..FinishInstall(1), 1)
		if '..IPMState().registered write "WARNING: the module ", ..#APPNAME, " is NOT registered with IPM in this image (the build compiled the sources directly).", !
		do ..Step("SCO REST API through "_##class(HGuard.Util.SCORest).Base(), ##class(HGuard.Util.SCORest).WaitReady(300, .version), 1)
		write "  SCO backend version ", version, !
		do ..Night()
		do ..Step("Humidity mode "_..ApplyMode(), $$$OK, 1)
		set log = ""
		do ..Step("SCO data model extended", ##class(HGuard.SCO.Model).Extend(.log), 1)
		write "  ", log, !
		do ..Step("Field-level audit trail: default watches", ##class(HGuard.Audit.Watch).EnsureDefaults(), 1)
		do ..Step("Own dataset in SCO", ##class(HGuard.SCO.Model).LoadOwnData(.log), 1)
		write "  ", log, !
		do ..Step("Classes on the custom objects compiled", ..CompileRuntime(), 1)
		do ..Step("Visitors with a warehouse of their own: "_..ApplyVisitors(), $$$OK, 1)
		do ..Step("SCO production", ##class(HGuard.SCO.Production).Ensure(.log), 1)
		write "  ", log, !
		set poll = ""
		do ..Step("First humidity poll", ##class(HGuard.Weather.PollService).Run(..#SITE, "start", .poll), 1)
		if $isobject(poll) write "  ", poll.Mode, " at ", poll.Clock, ": ", poll.Level, " from ", poll.Source, ", ", poll.Readings, " readings", !
		do ..Step("Cube of the damp windows", ##class(HGuard.SCO.Task).Refresh(0, 1), 1)
		do ..Step("Business KPIs", ##class(HGuard.KPI.Deploy).All(), 1)
		do ..Step("IRIS BI dashboard", ..LoadDashboards(), 1)
		do ..Step("SCO's task asked to look at the damp windows", ##class(HGuard.SCO.Task).Refresh(, , .seen), 1)
		write "  ", $select(seen = "":"nothing new for SCO", seen:"SCO has dealt with them", 1:"SCO deals with them at the next full minute"), !
		write "  SCO analysis text limits: ", ##class(HGuard.Humidity.Analysis).Limits(), !
		set ^HGuard.State("ready") = $zdatetime($horolog, 3)
		do ..WriteFile(..#READYFILE, ^HGuard.State("ready"))
		write "Ready after ", $fnumber($zhorolog - t0, "", 1), " s", !
	} catch ex {
		set sc = ex.AsStatus()
		write "After start FAILED: ", $system.Status.GetErrorText(sc), !
	}
	quit sc
}

/// The night to replay, worked out by Embedded Python (<class>HGuard.Humidity.Clock</class> Timeline) in a process of its
/// own. The start hook's process would otherwise load Python only for this and then compile classes for seconds, and IRIS
/// crashed it in about one start of 170.
ClassMethod Night() [ Private ]
{
	set asOf = ##class(HGuard.AsOf).Date()
	for try = 1:1:5 {
		quit:$data(^HGuard.Config("humidity", "timeline", asOf))
		job ##class(HGuard.Humidity.Clock).Timeline()::5
		for i = 1:1:50 {
			quit:$data(^HGuard.Config("humidity", "timeline", asOf))
			hang 0.1
		}
	}
}

/// Run the ObjectScript unit tests (tests/HGuard/Test/*.cls) and print a summary.
/// The process ends with exit status 1 when a test fails, so the calling shell (and CI) sees it.
ClassMethod RunTests(dir As %String = "") As %Status
{
	if dir = "" set dir = $get(^HGuard.Config("root"))_"tests/"
	set dir = ##class(%File).NormalizeDirectory(dir)
	if '##class(%File).DirectoryExists(dir_"HGuard") {
		write "No unit tests found in ", dir, !
		do $system.Process.Terminate($job, 1)
		quit $$$ERROR($$$GeneralError, "No unit tests found")
	}
	set ^UnitTestRoot = dir
	set previous = $order(^UnitTest.Result(""), -1)
	set sc = ##class(%UnitTest.Manager).RunTest("HGuard", "/nodelete")
	set id = $order(^UnitTest.Result(""), -1), passed = 0, failed = 0
	if (id = "") || (id = previous) {
		write "UNIT TESTS FAILED: no test results were recorded", !
		if $$$ISERR(sc) write "RunTest: ", $system.Status.GetErrorText(sc), !
		do $system.Process.Terminate($job, 1)
		quit $$$ERROR($$$GeneralError, "No test results")
	}
	set suite = ""
	for {
		set suite = $order(^UnitTest.Result(id, suite))
		quit:suite=""
		set case = ""
		for {
			set case = $order(^UnitTest.Result(id, suite, case))
			quit:case=""
			set method = "", methods = 0
			for {
				set method = $order(^UnitTest.Result(id, suite, case, method))
				quit:method=""
				set methods = methods + 1
				set node = $get(^UnitTest.Result(id, suite, case, method))
				if $listget(node, 1) = 1 {
					set passed = passed + 1
					continue
				}
				set failed = failed + 1
				write !, "FAILED ", case, ":", method, "  ", $listtostring(node, " | ", 1), !
				set n = ""
				for {
					set n = $order(^UnitTest.Result(id, suite, case, method, n))
					quit:n=""
					set assert = $get(^UnitTest.Result(id, suite, case, method, n))
					if $listget(assert, 1) '= 1 write "    ", $listtostring(assert, " | ", 1), !
				}
			}
			if 'methods && ($listget($get(^UnitTest.Result(id, suite, case)), 1) '= 1) {
				set failed = failed + 1
				write !, "FAILED ", case, "  ", $listtostring($get(^UnitTest.Result(id, suite, case)), " | ", 1), !
			}
		}
	}
	write !, "Unit tests: ", passed, " passed, ", failed, " failed (result ", id, ")", !
	if $$$ISERR(sc) write "RunTest: ", $system.Status.GetErrorText(sc), !
	if failed || 'passed || $$$ISERR(sc) {
		write "UNIT TESTS FAILED", !
		do $system.Process.Terminate($job, 1)
		quit $$$ERROR($$$GeneralError, "Unit tests failed")
	}
	write "UNIT TESTS PASSED", !
	quit $$$OK
}

/// Check the installation; one line per check. Returns an error when a check fails.
ClassMethod Verify() As %Status
{
	set failed = ""
	do ..Check("web application "_..#WEBAPP, ..WebApplicationExists(), "", .failed)
	// dataset
	set state = ##class(HGuard.API.V1).DatasetState()
	do ..Check("dataset loaded", state.loaded, state.rows_" of "_state.expected_" rows", .failed)
	set files = ##class(HGuard.Data.Download).Check(), good = 0
	for i = 0:1:files.%Size() - 1 { set:files.%Get(i).ok good = good + 1 }
	do ..Check("dataset files match dataset.json (SHA-256)", (good = files.%Size()) && (good > 0), good_" of "_files.%Size()_" files", .failed)
	// as-of cube versus SQL
	set facts = "", sc = $$$OK
	try {
		set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT FROM [HGuardLotExpiry]", , .sc)
		if $isobject(rs) set facts = rs.%GetOrdinalValue()
	} catch ex { set sc = ex.AsStatus() }
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.ProductInventory WHERE quantity > 0")
	set lots = $select(rs.%Next():rs.%Get("n"), 1:-1)
	do ..Check("as-of cube HGuardLotExpiry", (facts = lots) && (lots > 0), facts_" facts, "_lots_" lots in stock"_$select($$$ISERR(sc):" "_$system.Status.GetErrorText(sc), 1:""), .failed)
	// Embedded Python
	set version = ""
	try { set version = ##class(HGuard.Py).Version() } catch ex { set version = ex.DisplayString() }
	do ..Check("Embedded Python", $extract(version, 1, 2) = "3.", version, .failed)
	// as-of refresh task
	do ..Check("as-of refresh task", ..FindTask() '= "", "", .failed)
	// own dataset and workflow role
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM HGuard_Zone.Zone")
	set zones = $select(rs.%Next():rs.%Get("n"), 1:0)
	do ..Check("warehouse zones", zones = 5, zones_" zones", .failed)
	do ..Check("workflow role", ##class(EnsLib.Workflow.RoleDefinition).%ExistsId(##class(HGuard.SCO.Workflow).#ROLE), "", .failed)
	if failed '= "" quit $$$ERROR($$$GeneralError, "Failed checks:"_failed)
	quit $$$OK
}

/// Copy web/, python/, kpi/, dfi/, data/contest/ (the dataset manifest; the dataset itself is
/// downloaded), data/own/ and src-runtime/ from the source folder to <method>Home</method>. No weather
/// data is copied: the weather comes over HTTP, from the weather mock or the real services.
ClassMethod CopyFiles(root As %String) As %Status
{
	set home = ..Home()
	for dir = "web", "python", "kpi", "dfi", "data/contest", "data/own", "src-runtime" {
		set from = ##class(%File).NormalizeDirectory(root_dir)
		set to = ##class(%File).NormalizeDirectory(home_dir)
		if (from = to) || '##class(%File).DirectoryExists(from) continue
		// the downloaded dataset stays where it is (it is checked by SHA-256 before it is used)
		if dir '= "data/contest" do ##class(%File).RemoveDirectoryTree(to)
		if '##class(%File).DirectoryExists(to) && '##class(%File).CreateDirectoryChain(to) return $$$ERROR($$$GeneralError, "Cannot create "_to)
		if '##class(%File).CopyDir(from, to, 1) return $$$ERROR($$$GeneralError, "Cannot copy "_from_" to "_to)
	}
	quit $$$OK
}

/// Apply the HUMIDITY_MODE setting (replay, fixture or live). The replay starts again only when the
/// mode changes, so a container that is stopped and started keeps its replay position. Without the
/// setting, as after an install with IPM alone, live weather is used when no weather mock answers.
ClassMethod ApplyMode() As %String
{
	set env = $zconvert($zstrip($system.Util.GetEnviron("HUMIDITY_MODE"), "<>W"), "L")
	if (env '= "") && '##class(HGuard.Humidity.Clock).ValidMode(env) {
		write "  HUMIDITY_MODE '", env, "' is not replay, fixture or live; keeping ", ##class(HGuard.Humidity.Clock).Mode(), !
		set env = ""
	}
	if (env '= "") && (env '= $get(^HGuard.Config("humidity", "mode"))) do ##class(HGuard.Humidity.Clock).SetMode(env)
	if (env = "") && (##class(HGuard.Humidity.Clock).Mode() '= "live") && '..MockAnswers() {
		write "  No weather mock answers at ", ##class(HGuard.SCO.Production).MockHost(), ":", ##class(HGuard.SCO.Production).MockPort(), ": live weather instead of the replayed night", !
		do ##class(HGuard.Humidity.Clock).SetMode("live")
	}
	if $get(^HGuard.Config("humidity", "cursor")) = "" do ##class(HGuard.Humidity.Clock).Reset()
	quit ##class(HGuard.Humidity.Clock).Mode()_" (clock "_##class(HGuard.Humidity.Clock).Now()_")"
}

/// Apply the VISITORS setting: how many visitors of a public demo have a warehouse of their own at a time
/// (<class>HGuard.Visitor.Warehouse</class>). Without it everybody shares the one warehouse. Copies beyond the setting go.
ClassMethod ApplyVisitors() As %String
{
	set env = $zstrip($system.Util.GetEnviron("VISITORS"), "<>W")
	if (env '= "") && (env '? 1.3N) write "  VISITORS '", env, "' is not a whole number; nobody has a warehouse of their own", ! set env = ""
	set ^HGuard.Config("visitors") = +env
	do ##class(HGuard.Visitor.Warehouse).Keep(+env)
	quit $select(+env:"at most "_+env, 1:"none, everybody shares the one warehouse")
}

/// Whether the weather mock, which the replay and fixture modes get their weather from, answers.
ClassMethod MockAnswers() As %Boolean
{
	set request = ##class(%Net.HttpRequest).%New(), request.Timeout = 5
	set request.Server = ##class(HGuard.SCO.Production).MockHost(), request.Port = ##class(HGuard.SCO.Production).MockPort()
	set sc = request.Get("/mock/health")
	if $$$ISERR(sc) quit 0
	quit request.HttpResponse.StatusCode = 200
}

/// Compile the classes that use SCO's custom objects (src-runtime: the DTL into HumidityReading and
/// the cubes over HumidityReading and HumidityWindow). They cannot be compiled with the rest of the
/// module, because the custom objects only exist once SCO's Data Model API has created them.
ClassMethod CompileRuntime() As %Status
{
	set dir = ..Home()_"src-runtime/"
	quit $system.OBJ.ImportDir(dir, "*.cls", "ck-d", .errors, 1)
}

/// Load the IRIS BI pivots and dashboard (dfi/*.xml) once the cubes they use exist.
ClassMethod LoadDashboards() As %Status
{
	set dir = ..Home()_"dfi/"
	if '##class(%File).DirectoryExists(dir) quit $$$OK
	quit $system.OBJ.ImportDir(dir, "*.xml", "-d", .errors, 0)
}

/// A TLS client configuration in %SYS for the HTTPS weather services.
ClassMethod TLSConfiguration() As %Status
{
	set name = ..#TLSCONFIG
	new $namespace
	set $namespace = "%SYS"
	if ##class(Security.SSLConfigs).Exists(name) quit $$$OK
	set props("Description") = "Humidity Guard: HTTPS client for Open-Meteo and the US National Weather Service"
	set props("Type") = 0
	quit ##class(Security.SSLConfigs).Create(name, .props)
}

/// Create or update the web application. IRIS admits requests without valid credentials as
/// UnknownUser (with the application role for the namespace's code database, so the dispatch class
/// can run), and HGuard.API.Base answers them 401 with a Basic challenge. With password-only
/// authentication IRIS itself would answer such requests 404, and a browser would never ask for a login.
ClassMethod WebApplication() As %Status
{
	set ns = $namespace, resource = ..CodeDatabaseResource(ns)
	new $namespace
	set $namespace = "%SYS"
	set props("NameSpace") = ns
	set props("DispatchClass") = "HGuard.API.Dispatch"
	set props("Enabled") = 1
	set props("AutheEnabled") = 96
	set props("MatchRoles") = ":"_resource
	set props("Description") = "Humidity Guard: status page and REST API"
	if ##class(Security.Applications).Exists(..#WEBAPP) quit ##class(Security.Applications).Modify(..#WEBAPP, .props)
	quit ##class(Security.Applications).Create(..#WEBAPP, .props)
}

/// Resource of the database that holds the namespace's code, e.g. %DB_SC.
ClassMethod CodeDatabaseResource(ns As %String) As %String [ Private ]
{
	new $namespace
	set $namespace = "%SYS"
	set db = "", resource = ""
	if $$$ISOK(##class(Config.Namespaces).Get(ns, .nsprops)) set db = $get(nsprops("Routines"))
	if (db '= "") && $$$ISOK(##class(Config.Databases).Get(db, .dbprops)) {
		try { set resource = ##class(SYS.Database).%OpenId($get(dbprops("Directory"))).ResourceName } catch {}
	}
	quit $select(resource '= "":resource, 1:"%DB_"_$zconvert($select(db '= "":db, 1:ns), "U"))
}

ClassMethod WebApplicationExists() As %Boolean
{
	new $namespace
	set $namespace = "%SYS"
	quit ##class(Security.Applications).Exists(..#WEBAPP)
}

/// SCO ships the namespace's CSP application without Analytics, so the IRIS BI portal answers 403.
ClassMethod EnableAnalytics() As %Status
{
	set app = "/csp/"_$zconvert($namespace, "L")
	new $namespace
	set $namespace = "%SYS"
	if '##class(Security.Applications).Exists(app) quit $$$OK
	set sc = ##class(Security.Applications).Get(app, .props)
	if $$$ISERR(sc) quit sc
	if $get(props("DeepSeeEnabled")) quit $$$OK
	set change("DeepSeeEnabled") = 1
	quit ##class(Security.Applications).Modify(app, .change)
}

/// Build SCO's built-in cubes with SCO's own task (the one its daily schedule runs at midnight).
/// SCO's per-minute task synchronises the same cubes and can hold a cube lock (ERROR #20005) for a
/// while, so on that error the build is tried again every ten seconds, for at most five minutes. Any
/// other error ends it at once.
ClassMethod BuildSCOCubes() As %Status
{
	if '##class(%Dictionary.CompiledClass).%ExistsId("SC.Core.Tasks.BuildCubes") quit $$$OK
	for attempt = 1:1:30 {
		set sc = $$$OK
		try {
			set sc = $classmethod("SC.Core.Tasks.BuildCubes", "%New").OnTask()
		} catch ex {
			set sc = ex.AsStatus()
		}
		quit:$$$ISOK(sc)
		quit:$system.Status.GetErrorText(sc)'["#20005"
		write "  a cube is locked by SCO's per-minute task; trying again in 10 s (attempt ", attempt, " of 30)", !
		hang:attempt<30 10
	}
	quit sc
}

/// Schedule <class>HGuard.Task.AsOfRefresh</class> daily at 00:05 (once).
ClassMethod ScheduleTask() As %Status
{
	if ..FindTask() '= "" quit $$$OK
	set task = ##class(%SYS.Task).%New()
	set task.Name = ##class(HGuard.Task.AsOfRefresh).#TaskName
	set task.Description = "Rebuilds the as-of dependent cubes when the as-of date is 'today'"
	set task.NameSpace = $namespace
	set task.TaskClass = "HGuard.Task.AsOfRefresh"
	set task.TimePeriod = 0
	set task.TimePeriodEvery = 1
	set task.DailyFrequency = 0
	set task.DailyStartTime = 300
	quit task.%Save()
}

/// ID of the as-of refresh task, or "".
ClassMethod FindTask() As %String
{
	set id = ""
	try { set id = ##class(%SYS.Task).FindId(##class(HGuard.Task.AsOfRefresh).#TaskName) } catch {}
	quit id
}

ClassMethod Step(title As %String, sc As %Status, verbose As %Boolean = 1) [ Private ]
{
	if verbose write title, ": ", $select($$$ISOK(sc):"OK", 1:"FAILED "_$system.Status.GetErrorText(sc)), !
	$$$ThrowOnError(sc)
}

ClassMethod Check(name As %String, ok As %Boolean, detail As %String, ByRef failed As %String) [ Private ]
{
	write "CHECK ", name, ": ", $select(ok:"PASS", 1:"FAIL"), $select(detail '= "":" ("_detail_")", 1:""), !
	if 'ok set failed = failed_" "_name_";"
}

ClassMethod WriteFile(path As %String, text As %String) [ Private ]
{
	set file = ##class(%Stream.FileCharacter).%New()
	do file.LinkToFile(path)
	do file.WriteLine(text)
	do file.%Save()
}

}

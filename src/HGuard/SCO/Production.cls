Include (%occInclude, Ensemble)

/// Adds Humidity Guard's hosts to the SCO production that is running in the namespace (on the
/// Community Edition SC.Core.BP.SCDefaultProduction), through the Interoperability configuration API:
/// the configuration is changed and applied with Ens.Director.UpdateProduction, and SCO's production
/// class itself is not modified. The items are added again at every container start, so they are
/// always present while the application runs.
/// <ul>
/// <li>HGuard Weather Scheduler: timer service, asks for a poll when something changed;</li>
/// <li>HGuard Weather Poll: service without adapter, polls on request (REST API, start hook);</li>
/// <li>HGuard Weather Router: process, fetches the forecast and writes the readings;</li>
/// <li>HGuard Open-Meteo and HGuard NWS: HTTP operations for the two weather services (live mode);</li>
/// <li>HGuard Open-Meteo Mock and HGuard NWS Mock: the same operation classes, pointed at the
/// weather-mock container, which serves recorded answers at the services' paths (replay and fixture
/// modes);</li>
/// <li>HGuard Field Audit: timer service, records watched fields changed outside Humidity Guard;</li>
/// <li>HGuard Humidity Analysis: the BPL issue analysis (named by the KPI's analysisService);</li>
/// <li>HGuard Shift Lead: EnsLib.Workflow.Operation, the human step (its workflow role has the same name);</li>
/// <li>SC.Core.BP.Service.SingleIssueBS: SCO's single-issue analysis service, which SCO's
/// documentation lists for productions with issue analysis and which the Community Edition
/// production lacks;</li>
/// <li>HGuard Visitors, only with the setting VISITORS: the work for the visitors' copies of the warehouse
/// (<class>HGuard.Visitor.Operation</class>), two at a time.</li>
/// </ul>
/// One setting of an SCO host is changed: "Queue Issue Analysis" hands new issues to their analysis on a timer, every
/// 30 seconds in SCO's production and every <parameter>ANALYSISTIMER</parameter> here, so that the question to the
/// shift lead follows the issue at once.
Class HGuard.SCO.Production
{

/// Seconds between two looks of SCO's service "Queue Issue Analysis" for issues that need an analysis.
Parameter ANALYSISTIMER = 2;

/// Item name, class, pool size, settings (Target:Name=Value;...).
ClassMethod Items() As %List
{
	set tls = ##class(HGuard.Setup).#TLSCONFIG
	set http = "Adapter:HTTPPort=443;Adapter:SSLConfig="_tls_";Adapter:ResponseTimeout=15;Adapter:ConnectTimeout=10;Host:FailureTimeout=20;Host:RetryInterval=5"
	set mock = "Adapter:HTTPServer="_..MockHost()_";Adapter:HTTPPort="_..MockPort()_";Adapter:ResponseTimeout=10;Adapter:ConnectTimeout=5;Host:FailureTimeout=10;Host:RetryInterval=5"
	// with visitors several nights run at the same time, and an answer keeps the analysis process for five seconds
	set several = ''$get(^HGuard.Config("visitors"))
	quit $select(several:$listbuild($listbuild("HGuard Visitors", "HGuard.Visitor.Operation", 2, "")), 1:"")_$listbuild(
		$listbuild("HGuard Weather Scheduler", "HGuard.Weather.SchedulerService", 1, "Adapter:CallInterval=30"),
		$listbuild("HGuard Weather Poll", "HGuard.Weather.PollService", 0, ""),
		$listbuild("HGuard Weather Router", "HGuard.Weather.Router", 1, ""),
		$listbuild("HGuard Open-Meteo", "HGuard.Weather.OpenMeteoOperation", 1, "Adapter:HTTPServer=api.open-meteo.com;"_http),
		$listbuild("HGuard NWS", "HGuard.Weather.NWSOperation", 1, "Adapter:HTTPServer=api.weather.gov;"_http),
		$listbuild("HGuard Open-Meteo Mock", "HGuard.Weather.OpenMeteoOperation", 1, mock),
		$listbuild("HGuard NWS Mock", "HGuard.Weather.NWSOperation", 1, mock),
		$listbuild("HGuard Field Audit", "HGuard.Audit.ScanService", 1, "Adapter:CallInterval=60"),
		$listbuild("HGuard Humidity Analysis", "HGuard.BP.HumidityAnalysis", $select(several:4, 1:1), ""),
		$listbuild("HGuard Shift Lead", "EnsLib.Workflow.Operation", 1, "Host:AutoCreateRole=1"),
		$listbuild("SC.Core.BP.Service.SingleIssueBS", "SC.Core.BP.Service.SingleIssueBS", 0, ""))
}

/// Host name of the weather mock (WEATHER_MOCK_HOST, default weather-mock, the compose service).
ClassMethod MockHost() As %String
{
	set host = $zstrip($system.Util.GetEnviron("WEATHER_MOCK_HOST"), "<>W")
	quit $select(host '= "":host, 1:"weather-mock")
}

/// Port of the weather mock inside the compose network (WEATHER_MOCK_PORT, default 8080).
ClassMethod MockPort() As %Integer
{
	set port = $zstrip($system.Util.GetEnviron("WEATHER_MOCK_PORT"), "<>W")
	quit $select(port ? 1.5N:+port, 1:8080)
}

/// Add the missing items to the running production and apply the change. <var>log</var> lists what
/// was added.
ClassMethod Ensure(Output log As %String) As %Status
{
	set sc = $$$OK, log = ""
	try {
		$$$ThrowOnError(##class(Ens.Director).GetProductionStatus(.name, .state))
		if name = "" $$$ThrowStatus($$$ERROR($$$GeneralError, "No production is configured in namespace "_$namespace))
		set production = ##class(Ens.Config.Production).%OpenId(name)
		if '$isobject(production) $$$ThrowStatus($$$ERROR($$$GeneralError, "Cannot open the configuration of "_name))
		set items = ..Items(), ptr = 0, added = 0
		while $listnext(items, ptr, spec) {
			set itemName = $list(spec, 1), exists = 0
			for i = 1:1:production.Items.Count() {
				if production.Items.GetAt(i).Name = itemName set exists = 1
			}
			continue:exists
			set item = ##class(Ens.Config.Item).%New()
			set item.Name = itemName, item.ClassName = $list(spec, 2), item.PoolSize = $list(spec, 3), item.Enabled = 1
			set settings = $list(spec, 4)
			for k = 1:1:$length(settings, ";") {
				set one = $piece(settings, ";", k)
				continue:one=""
				set setting = ##class(Ens.Config.Setting).%New()
				set setting.Target = $piece(one, ":", 1)
				set setting.Name = $piece($piece(one, ":", 2, *), "=", 1)
				set setting.Value = $piece(one, "=", 2, *)
				do item.Settings.Insert(setting)
			}
			do production.Items.Insert(item)
			set added = added + 1, log = log_itemName_"; "
		}
		if ..Quicken(production) set added = added + 1, log = log_"a new analysis every "_..#ANALYSISTIMER_" s; "
		if added $$$ThrowOnError(production.%Save())
		// also when an earlier try was cut short after it had saved the items and before it applied them
		if added || ((state = 1) && ##class(Ens.Director).ProductionNeedsUpdate()) {
			if state = 1 {
				$$$ThrowOnError(##class(Ens.Director).UpdateProduction(60))
			} else {
				$$$ThrowOnError(##class(Ens.Director).StartProduction(name))
			}
		}
		set log = name_": "_$select(added:"added "_log, 1:"all items present")
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Set the timer of SCO's service "Queue Issue Analysis". Returns 1 when it was slower before.
ClassMethod Quicken(production As Ens.Config.Production) As %Boolean [ Private ]
{
	for i = 1:1:production.Items.Count() {
		set item = production.Items.GetAt(i)
		continue:item.Name'="Queue Issue Analysis"
		for j = 1:1:item.Settings.Count() {
			set timer = item.Settings.GetAt(j)
			continue:timer.Name'="CallInterval"
			if timer.Value <= ..#ANALYSISTIMER return 0
			set timer.Value = ..#ANALYSISTIMER
			return 1
		}
	}
	quit 0
}

/// True when every item is in the running production's configuration.
ClassMethod Present() As %Boolean
{
	set ok = 1
	try {
		do ##class(Ens.Director).GetProductionStatus(.name, .state)
		set production = ##class(Ens.Config.Production).%OpenId(name)
		set items = ..Items(), ptr = 0
		while $listnext(items, ptr, spec) {
			set found = 0
			for i = 1:1:production.Items.Count() {
				if production.Items.GetAt(i).Name = $list(spec, 1) set found = 1
			}
			if 'found set ok = 0
		}
	} catch {
		set ok = 0
	}
	quit ok
}

}

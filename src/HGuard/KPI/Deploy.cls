Include %occInclude

/// Deploys the Business KPI definitions in the module's kpi/ folder through SCO's Analytics API
/// (<code>/api/SC/scbi/v1/kpi/definitions</code>): POST when the KPI is new, PUT when it exists, so
/// running it again is harmless.
/// <p>Before anything is sent, each definition is checked for the SCO 1.7.3 behaviours that break KPIs
/// without an error message:</p>
/// <ul>
/// <li>the description is copied into every issue, and SC.Data.Issue.description holds 128 characters,
/// so an issue KPI with a longer description silently raises no issues;</li>
/// <li>an issue KPI on a cube without a &lt;listing&gt; makes /kpiissues fail and stops SCO's per-minute
/// issue task for every KPI;</li>
/// <li>a KPI condition must be a single member (sets, ranges and functions need SCO 1.8).</li>
/// </ul>
Class HGuard.KPI.Deploy
{

/// Validate and deploy every kpi/*.json file. Returns an error when any KPI fails.
ClassMethod All(dir As %String = "", verbose As %Boolean = 1) As %Status
{
	set sc = $$$OK, deployed = 0, failed = 0
	if dir = "" set dir = ##class(HGuard.Setup).Home()_"kpi/"
	set dir = ##class(%File).NormalizeDirectory(dir)
	set files = ##class(%ResultSet).%New("%File:FileSet")
	do files.Execute(dir, "*.json", "Name", 0)
	set report = []
	while files.Next() {
		set path = files.Get("Name"), name = ##class(%File).GetFilename(path), def = ""
		try {
			set stream = ##class(%Stream.FileCharacter).%New()
			set stream.TranslateTable = "UTF8"
			$$$ThrowOnError(stream.LinkToFile(path))
			set def = {}.%FromJSON(stream)
			set problems = ..Validate(def)
			if problems '= "" $$$ThrowStatus($$$ERROR($$$GeneralError, problems))
			set result = ..Put(def)
			set deployed = deployed + 1
			do report.%Push({"file":(name), "kpi":(def.name), "result":(result)})
			if verbose write "KPI ", def.name, ": ", result, !
		} catch ex {
			set failed = failed + 1, text = ex.DisplayString()
			if ex.%IsA("%Exception.StatusException") set text = $system.Status.GetErrorText(ex.AsStatus())
			set sc = $$$ADDSC(sc, $$$ERROR($$$GeneralError, name_": "_text))
			do report.%Push({"file":(name), "error":(text)})
			if verbose write "KPI file ", name, " FAILED: ", text, !
		}
	}
	set ^HGuard.Config("kpi") = {"deployedAt":($zdatetime($horolog, 3)), "deployed":(deployed), "failed":(failed), "items":(report)}.%ToJSON()
	quit sc
}

/// Problems with one definition, as text ("" when there are none).
ClassMethod Validate(def As %DynamicObject) As %String
{
	set p = ""
	set name = def.name, spec = def.deepseeKpiSpec
	if (name = "") || (name '? 1A.(1AN,1"_")) set p = p_"; name must start with a letter and contain letters, digits or _"
	if $length(def.description) > 128 set p = p_"; description is "_$length(def.description)_" characters, SCO issues keep 128"
	if '$isobject(spec) quit $extract(p_"; deepseeKpiSpec is missing", 3, *)
	set cube = spec.cube, cls = ""
	try { set cls = ##class(%DeepSee.Utils).%GetCubeClass(cube) } catch {}
	if cls = "" {
		set p = p_"; cube "_cube_" does not exist"
	} elseif def.issueKpi {
		set listings = 0
		try {
			set model = $classmethod(cls, "%GetModel")
			set listings = model.listings.Count()
		} catch {}
		if 'listings set p = p_"; issue KPI on cube "_cube_" which has no <listing>"
	}
	for list = spec.kpiConditions, spec.baseConditions {
		if '$isobject(list) continue
		set iter = list.%GetIterator()
		while iter.%GetNext(.k, .cond) {
			if (cond '? 1"[".E1"].&["1.E1"]") || (cond [ ":") || (cond [ "{") set p = p_"; condition "_cond_" is not a single member reference"
		}
	}
	quit $extract(p, 3, *)
}

/// Create or update one KPI through the Analytics API; returns "created" or "updated".
ClassMethod Put(def As %DynamicObject) As %String
{
	set api = ##class(HGuard.Util.SCORest).Prefix()_"/scbi/v1/kpi/definitions"
	set name = def.name
	set code = ##class(HGuard.Util.SCORest).Call("GET", api_"/"_name, , .body, .error)
	set exists = 0
	if code = 200 {
		try {
			set found = {}.%FromJSON(body)
			set exists = (found.name = name)
		} catch {}
	}
	if exists {
		set code = ##class(HGuard.Util.SCORest).Call("PUT", api_"/"_name, def.%ToJSON(), .body, .error)
		set result = "updated"
	} else {
		set code = ##class(HGuard.Util.SCORest).Call("POST", api, def.%ToJSON(), .body, .error)
		set result = "created"
	}
	if (code '= 200) && (code '= 201) {
		$$$ThrowStatus($$$ERROR($$$GeneralError, "HTTP "_code_" "_error_" "_$extract(body, 1, 500)))
	}
	quit result
}

}

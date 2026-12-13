Include %occInclude

/// A storage zone of a warehouse (part of the application's own dataset, data/own/zones.csv).
/// The draft factor says how much of the outdoor air reaches the zone while the dock doors stand
/// open (see python/hguard_indoor.py); the climate-controlled zone is where lots at risk are moved;
/// the goods-in zone is where supplier deliveries are unloaded (see python/hguard_plan.py). A visitor's copy of a
/// warehouse (<class>HGuard.Visitor.Warehouse</class>) has the zones of the original.
Class HGuard.Zone.Zone Extends %Persistent
{

Property ZoneId As %String(MAXLEN = 16) [ Required ];

Property SiteLocationId As %String(MAXLEN = 64) [ Required ];

Property Name As %String(MAXLEN = 100);

Property DraftFactor As %Numeric(SCALE = 2);

Property BaselineRelativeHumidity As %Numeric(SCALE = 1);

Property ClimateControlled As %Boolean;

Property CapacityLots As %Integer;

/// Supplier deliveries are unloaded here.
Property GoodsIn As %Boolean;

Property Description As %String(MAXLEN = 300);

Index ZoneKey On (SiteLocationId, ZoneId) [ Unique ];

/// Load (or reload) zones.csv from the installed data/own folder.
ClassMethod Load(dir As %String = "") As %Status
{
	set sc = $$$OK
	try {
		if dir = "" set dir = ##class(HGuard.Setup).Home()_"data/own/"
		set rows = ##class(HGuard.Zone.Zone).ReadCsv(dir_"zones.csv")
		do ..%KillExtent()
		for i = 0:1:rows.%Size() - 1 {
			set r = rows.%Get(i), z = ..%New()
			set z.ZoneId = r.zoneId, z.SiteLocationId = r.siteLocationId, z.Name = r.name
			set z.DraftFactor = +r.draftFactor, z.BaselineRelativeHumidity = +r.baselineRelativeHumidity
			set z.ClimateControlled = +r.climateControlled, z.CapacityLots = +r.capacityLots, z.GoodsIn = +r.goodsIn, z.Description = r.description
			$$$ThrowOnError(z.%Save())
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// The zones of a site as a JSON array (the shape python/hguard_indoor.py expects).
ClassMethod AsJSON(site As %String) As %DynamicArray
{
	set out = []
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ZoneId, Name, DraftFactor, BaselineRelativeHumidity, ClimateControlled, CapacityLots, GoodsIn, Description FROM HGuard_Zone.Zone WHERE SiteLocationId = ? ORDER BY ZoneId", ##class(HGuard.Visitor.Warehouse).Original(site))
	while rs.%Next() {
		do out.%Push({"zoneId":(rs.ZoneId), "name":(rs.Name), "draftFactor":(+rs.DraftFactor), "baselineRelativeHumidity":(+rs.BaselineRelativeHumidity), "climateControlled":(+rs.ClimateControlled), "capacityLots":(+rs.CapacityLots), "goodsIn":(+rs.GoodsIn), "description":(rs.Description)})
	}
	quit out
}

/// The zone of a site where supplier deliveries are unloaded, or "".
ClassMethod GoodsInZone(site As %String) As %String
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 ZoneId FROM HGuard_Zone.Zone WHERE SiteLocationId = ? AND GoodsIn = 1 ORDER BY ZoneId", ##class(HGuard.Visitor.Warehouse).Original(site))
	quit $select(rs.%Next():rs.ZoneId, 1:"")
}

/// True when the site has a zone with this id.
ClassMethod Exists(site As %String, zone As %String) As %Boolean
{
	quit ..ZoneKeyExists(##class(HGuard.Visitor.Warehouse).Original(site), zone)
}

/// Rows of a CSV file with a header row, as a JSON array of objects (values are text).
/// Handles quoted fields with commas and doubled quotes.
ClassMethod ReadCsv(path As %String) As %DynamicArray
{
	set stream = ##class(%Stream.FileCharacter).%New()
	set stream.TranslateTable = "UTF8"
	$$$ThrowOnError(stream.LinkToFile(path))
	set out = [], header = ""
	while 'stream.AtEnd {
		set line = $zstrip(stream.ReadLine(), ">", $char(13))
		if $zstrip(line, "<>W") = "" continue
		if $extract(line) = $char(65279) set line = $extract(line, 2, *)
		set fields = ..SplitCsv(line)
		if header = "" { set header = fields continue }
		set row = {}
		for i = 1:1:$listlength(header) { do row.%Set($list(header, i), $listget(fields, i)) }
		do out.%Push(row)
	}
	quit out
}

ClassMethod SplitCsv(line As %String) As %List
{
	set out = "", field = "", quoted = 0, i = 0, n = $length(line)
	while i < n {
		set i = i + 1, c = $extract(line, i)
		if quoted {
			if c = """" {
				if $extract(line, i + 1) = """" { set field = field_"""", i = i + 1 } else { set quoted = 0 }
			} else { set field = field_c }
		} elseif c = """" {
			set quoted = 1
		} elseif c = "," {
			set out = out_$listbuild(field), field = ""
		} else {
			set field = field_c
		}
	}
	quit out_$listbuild(field)
}

}

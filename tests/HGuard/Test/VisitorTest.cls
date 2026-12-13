Include %occInclude

/// A visitor's copy of the warehouse (HGuard.Visitor.Warehouse): what is copied into SCO, what stays the original's, and
/// that nothing is left when the copy goes. Two visitors who play at the same time: tests/py/test_visitors.py.
Class HGuard.Test.VisitorTest Extends %UnitTest.TestCase
{

/// The number of the copy made here, far above the ones that visitors get.
Parameter COPY = 900001;

Method TestUids()
{
	do $$$AssertEquals(##class(HGuard.Visitor.Warehouse).Number("LOC-WARE-001"), 0, "the original")
	do $$$AssertEquals(##class(HGuard.Visitor.Warehouse).Number("LOC-WARE-001.7"), 7)
	do $$$AssertEquals(##class(HGuard.Visitor.Warehouse).Original("LOC-WARE-001.7"), "LOC-WARE-001")
	do $$$AssertEquals(##class(HGuard.Visitor.Warehouse).Original("51c8e409-2eed-41fb-8d49-3b019809dd0e-10"), "51c8e409-2eed-41fb-8d49-3b019809dd0e-10")
	do $$$AssertEquals(##class(HGuard.Visitor.Warehouse).SiteOf("51c8e409-2eed-41fb-8d49-3b019809dd0e-10.12"), "LOC-WARE-001.12", "a delivery line of copy 12")
	do $$$AssertEquals(##class(HGuard.Visitor.Warehouse).SiteOf("PART003"), "LOC-WARE-001", "the products belong to all")
	for table = "Location", "ProductInventory", "SupplyShipment", "SupplyShipmentLine" {
		do $$$AssertEquals(..Rows(table, "uid LIKE '%.%'"), 0, "no uid of the dataset has a dot: "_table)
	}
}

/// Who has to go when a newcomer arrives and all places are taken: the visitor whose last click was the longest ago,
/// and nobody who has clicked within the last ten minutes.
Method TestPlaces()
{
	set setting = $get(^HGuard.Config("visitors")), ^HGuard.Config("visitors") = 2, now = ##class(HGuard.Visitor.Warehouse).Now()
	try {
		set ^HGuard.State("copy", ..#COPY + 1) = $listbuild("unit-test-1", now - 3600, "")
		do $$$AssertTrue(##class(HGuard.Visitor.Warehouse).Room(), "one of two places is free")
		set ^HGuard.State("copy", ..#COPY + 2) = $listbuild("unit-test-2", now - 5, "")
		do $$$AssertEquals(##class(HGuard.Visitor.Warehouse).Oldest(.used), ..#COPY + 1)
		do $$$AssertEquals(now - used, 3600)
		do $$$AssertTrue(##class(HGuard.Visitor.Warehouse).Room(), "the visitor of an hour ago makes room")
		set $list(^HGuard.State("copy", ..#COPY + 1), 2) = now - 60
		do $$$AssertNotTrue(##class(HGuard.Visitor.Warehouse).Room(), "both have clicked a minute ago at most")
	} catch ex {
		do $$$AssertStatusOK(ex.AsStatus())
	}
	kill ^HGuard.State("copy", ..#COPY + 1), ^HGuard.State("copy", ..#COPY + 2)
	set ^HGuard.Config("visitors") = setting
}

Method TestACopyInSCO()
{
	set site = "LOC-WARE-001."_..#COPY, mine = "uid LIKE '%."_..#COPY_"'"
	set lots = ..Rows("ProductInventory", "1 = 1"), history = ##class(HGuard.Audit.Trail).SetupCount()
	do ##class(HGuard.Audit.Trail).Scan()
	do $$$AssertStatusOK(##class(HGuard.Visitor.Warehouse).Make(site), "the copy is made")
	do $$$AssertEquals(..Rows("Location", mine), 1)
	do $$$AssertEquals(..Rows("ProductInventory", mine_" AND siteLocationId = '"_site_"'"), lots, "every lot")
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.ProductInventory c JOIN SC_Data.ProductInventory o ON c.uid = o.uid || '."_..#COPY_"' WHERE c.productId = o.productId AND c.quantity = o.quantity AND c.expirationDate = o.expirationDate")
	do rs.%Next()
	do $$$AssertEquals(rs.%Get("n"), lots, "with its product, units and expiry date")
	// the dataset's deliveries of the replayed night: 7 shipments with 11 lines arrive in the damp hours (tests/py/oracle_humidity.py)
	set damp = " AND estimatedTimeOfArrival >= '2026-12-14 06:00:00' AND estimatedTimeOfArrival < '2026-12-14 16:00:00'"
	do $$$AssertEquals(..Rows("SupplyShipment", mine_damp), 7, "the deliveries of the damp hours")
	do $$$AssertEquals(..Rows("SupplyShipmentLine", mine_" AND supplyShipmentId IN (SELECT uid FROM SC_Data.SupplyShipment WHERE "_mine_damp_")"), 11, "and their lines")
	// the lots stand where the own dataset puts them, also when somebody has moved the original's
	set places = ##class(HGuard.Zone.Zone).ReadCsv(##class(HGuard.Setup).Home()_"data/own/lot_zones.csv"), right = 0, wrong = 0
	for i = 0:1:places.%Size() - 1 {
		set lot = places.%Get(i)
		if ##class(HGuard.Audit.Trail).Value("ProductInventory", "storageZone", lot.uid_"."_..#COPY) = lot.storageZone { set right = right + 1 } else { set wrong = wrong + 1 }
	}
	do $$$AssertEquals(right_" right, "_wrong_" wrong", places.%Size()_" right, 0 wrong", "the first place of every lot")
	// the same zones, the same night, a clock of its own
	do $$$AssertEquals(##class(HGuard.Zone.Zone).AsJSON(site).%Size(), 5)
	do $$$AssertEquals(##class(HGuard.Humidity.Analysis).FreeLots(site, "C"), 6, "free places of the climate room")
	do $$$AssertEquals(##class(HGuard.Humidity.Readings).Outdoor(site, "2026-12-14T06:00:00Z", "2026-12-14T16:00:00Z").%Size(), 10)
	set now = ##class(HGuard.Humidity.Clock).Now()
	do ##class(HGuard.Humidity.Clock).MoveTo("2026-12-14T11:00:00Z", site)
	do $$$AssertEquals(##class(HGuard.Humidity.Clock).Now(site), "2026-12-14T11:00:00Z")
	do $$$AssertEquals(##class(HGuard.Humidity.Clock).Now(), now, "the original's clock stands")
	// the field history: the copy has its own, and the scan sees nothing that somebody else has done
	do ##class(HGuard.Audit.Trail).Scan(.detected)
	do $$$AssertEquals(detected, 0, "the scan knows the copies")
	do $$$AssertEquals(##class(HGuard.Audit.Trail).SetupCount(), history, "the original's history is as it was")
	do $$$AssertEquals(##class(HGuard.Audit.Trail).SetupCount(site), history, "the copy's starts like it")
	do $$$AssertEquals(##class(HGuard.Audit.Trail).Changes({"site":(site), "object":"ProductInventory", "hideSetup":1}).%Size(), 0, "nobody has moved a lot in it")
	do $$$AssertEquals(..Count(), 30938, "the dataset's rows are counted without it")

	do ##class(HGuard.Visitor.Warehouse).Remove(..#COPY)
	for table = "Location", "ProductInventory", "SupplyShipment", "SupplyShipmentLine" {
		do $$$AssertEquals(..Rows(table, mine), 0, "gone: "_table)
	}
	do $$$AssertEquals(..Rows("ProductInventory", "1 = 1"), lots, "the original's lots are still there")
	do ##class(HGuard.Audit.Trail).Scan(.detected)
	do $$$AssertEquals(detected, 0, "the scan has forgotten the copy")
	do $$$AssertEquals(##class(HGuard.Audit.Trail).SetupCount(), history)
}

ClassMethod Rows(table As %String, where As %String) As %Integer
{
	set statement = ##class(%SQL.Statement).%New(1), sc = statement.%Prepare("SELECT COUNT(*) AS n FROM SC_Data."_table_" WHERE "_where)
	if $$$ISERR(sc) quit $system.Status.GetErrorText(sc)
	set rs = statement.%Execute()
	quit $select(rs.%SQLCODE < 0:"SQLCODE "_rs.%SQLCODE_" "_rs.%Message, rs.%Next():+rs.%Get("n"), 1:"")
}

/// The rows of the dataset as the application counts them while there is a copy.
ClassMethod Count() As %Integer
{
	set ^HGuard.State("copy", ..#COPY) = $listbuild("unit-test", 0, "")
	set rows = ##class(HGuard.API.V1).DatasetState().rows
	kill ^HGuard.State("copy", ..#COPY)
	quit rows
}

}

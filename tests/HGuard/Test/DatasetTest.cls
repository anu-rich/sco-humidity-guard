/// The contest dataset as loaded into SC_Data, checked against the CSV files themselves.
Class HGuard.Test.DatasetTest Extends %UnitTest.TestCase
{

/// Contest file and SC_Data table, written out here rather than taken from the loader.
Parameter FILES = "locations.csv:Location,carriers.csv:Carrier,customers.csv:Customer,suppliers.csv:Supplier,products.csv:Product,BOM.csv:BOM,inventoryThresholds.csv:InventoryThreshold,productInventory.csv:ProductInventory,demandPlan.csv:DemandPlan,purchaseOrders.csv:PurchaseOrder,purchaseOrderLines.csv:PurchaseOrderLine,supplyShipments.csv:SupplyShipment,supplyShipmentLines.csv:SupplyShipmentLine,salesOrders.csv:SalesOrder,salesOrderLines.csv:SalesOrderLine,salesShipments.csv:SalesShipment,salesShipmentLines.csv:SalesShipmentLine";

Method TestEveryFileLoaded()
{
	set dir = ##class(HGuard.Setup).Home()_"data/contest/", total = 0
	for i = 1:1:$length(..#FILES, ",") {
		set pair = $piece(..#FILES, ",", i), file = $piece(pair, ":", 1), table = $piece(pair, ":", 2)
		set lines = ..DataLines(dir_file), total = total + lines
		do $$$AssertEquals(##class(HGuard.Data.Loader).Count(table), lines, table_" has one row per line of "_file)
	}
	do $$$AssertEquals(total, 30938, "the contest files hold 30,938 data rows")
}

Method TestFilesWereDownloadedAndMatchTheManifest()
{
	set manifest = ##class(HGuard.Data.Download).Manifest()
	do $$$AssertEquals(manifest.commit, "90f15b90705043aab2cd79092db925acc3604a62", "pinned commit")
	set checks = ##class(HGuard.Data.Download).Check()
	do $$$AssertEquals(checks.%Size(), 18, "17 CSV files and the licence")
	for i = 0:1:checks.%Size() - 1 {
		do $$$AssertTrue(checks.%Get(i).ok, checks.%Get(i).file_" matches its SHA-256")
	}
	// the module does not ship the data: the source folder of the module has only the manifest
	set root = $get(^HGuard.Config("root"))
	do $$$AssertNotTrue(##class(%File).Exists(root_"data/contest/productInventory.csv"), "no contest CSV in the module source")
}

Method TestDownloadProblemsAreReported()
{
	set file = {"path":"dataset/carriers.csv", "bytes":101, "sha256":"d695064972435872dfd46cdd3e29888eba22b99d1dc3c247952b970f65859d34"}
	set path = ##class(%File).TempFilename("csv")
	// a commit that does not exist
	set why = ##class(HGuard.Data.Download).Fetch("https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/0000000000000000000000000000000000000000/dataset/carriers.csv", file, path)
	do $$$AssertEquals(why, "HTTP 404", "a missing file is reported with its HTTP status")
	// the right file with a wrong hash in the manifest
	set file.sha256 = "0000000000000000000000000000000000000000000000000000000000000000"
	set why = ##class(HGuard.Data.Download).Fetch("https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/90f15b90705043aab2cd79092db925acc3604a62/dataset/carriers.csv", file, path)
	do $$$AssertTrue(why [ "does not match", "a changed file is refused: "_why)
	do $$$AssertNotTrue(##class(%File).Exists(path) && (##class(%File).GetFileSize(path) > 0), "nothing is written for a refused file")
	do ##class(%File).Delete(path)
}

Method TestDeliveryDateFillsActualArrival()
{
	// SCO's shipment cubes read actualTimeOfArrival, so DeliveryDate fills both columns
	set sql = "SELECT SUM(CASE WHEN deliveredDateTime IS NOT NULL THEN 1 ELSE 0 END) AS delivered, "_
		"SUM(CASE WHEN actualTimeOfArrival IS NOT NULL THEN 1 ELSE 0 END) AS arrived FROM SC_Data.SupplyShipment"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
	do rs.%Next()
	do $$$AssertEquals(rs.%Get("delivered"), 1667, "1,667 supply shipments are delivered")
	do $$$AssertEquals(rs.%Get("arrived"), rs.%Get("delivered"), "each has an actual arrival time")
}

Method TestCoordinatesSplit()
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT latitude, longitude, name FROM SC_Data.Location WHERE uid = 'LOC-WARE-001'")
	do $$$AssertTrue(rs.%Next(), "the warehouse location exists")
	do $$$AssertEquals(+rs.%Get("latitude"), 40.26407)
	do $$$AssertEquals(+rs.%Get("longitude"), -76.79541)
	do $$$AssertEquals(rs.%Get("name"), "CrunchCo Distribution Center")
}

/// Non-empty lines after the header.
ClassMethod DataLines(path As %String) As %Integer
{
	set stream = ##class(%Stream.FileCharacter).%New(), n = -1
	do stream.LinkToFile(path)
	while 'stream.AtEnd {
		set line = $zstrip(stream.ReadLine(), "<>W")
		if line '= "" set n = n + 1
	}
	quit $select(n < 0:0, 1:n)
}

}

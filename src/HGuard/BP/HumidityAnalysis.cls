/// SCO issue analysis for damp-air issues (the KPI HGuardDampWindowAhead names this process in its
/// analysisService, so SCO's per-minute task starts it for every new issue).
/// <ol>
/// <li>Works on the analysis record SCO created for this run (request.issueAnalysisId).</li>
/// <li>Finds the lots at risk (weighed with their expiry), the supplier deliveries due in the damp
/// window, the plan for the climate room, another zone that would do, the severity, the urgency and the options
/// (<class>HGuard.Humidity.Analysis</class>) and writes them into SCO's analysis and scenarios.</li>
/// <li>Nothing at risk: saves the analysis and ends.</li>
/// <li>Lots or delivery lines at risk: hands the issue to the workflow (saveWorkflowAnalysisToIssue) and
/// asks the shift lead through the Interoperability Workflow operation "HGuard Shift Lead". The answer
/// comes from SCO's completeissueworkflow API (the Humidity Guard page calls it) or from the Workflow
/// inbox.</li>
/// <li>Carries out the decision (options A and B move the lots to a safe zone and mark the delivery lines to be
/// received there, through SCO's Data API, each change recorded in the field-level audit trail) and
/// reports the result to SCO, which closes the issue.</li>
/// </ol>
Class HGuard.BP.HumidityAnalysis Extends Ens.BusinessProcessBPL [ DependsOn = HGuard.Humidity.Analysis ]
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext' height='1400' width='1200'>
<context>
<property name='summary' type='%String' instantiate='0'>
<parameters>
<parameter name='MAXLEN' value=''/>
</parameters>
</property>
<property name='atRisk' type='%Integer' instantiate='0'/>
<property name='taskSubject' type='%String' instantiate='0'>
<parameters>
<parameter name='MAXLEN' value='250'/>
</parameters>
</property>
<property name='taskMessage' type='%String' instantiate='0'>
<parameters>
<parameter name='MAXLEN' value=''/>
</parameters>
</property>
<property name='taskActions' type='%String' instantiate='0'/>
<property name='decision' type='%String' instantiate='0'/>
<property name='decidedBy' type='%String' instantiate='0'>
<parameters>
<parameter name='MAXLEN' value='128'/>
</parameters>
</property>
<property name='outcome' type='%String' instantiate='0'>
<parameters>
<parameter name='MAXLEN' value='2000'/>
</parameters>
</property>
</context>
<sequence xend='200' yend='1200'>
<assign name='Load the issue' property='context.issueId' value='request.issueId' action='set' xpos='200' ypos='250'/>
<code name='Use the analysis record of this run' xpos='200' ypos='350'>
<![CDATA[ set existing = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)
 if $isobject(existing) set context.analysis = existing]]>
</code>
<assign name='Name the process' property='context.analysis.processName' value='request.targetProcess' action='set' xpos='200' ypos='450'/>
<code name='Analyse lots, zones, severity and urgency' xpos='200' ypos='550'>
<![CDATA[ set result = ##class(HGuard.Humidity.Analysis).Analyze(request.issueId)
 set context.summary = result.%ToJSON()
 set context.atRisk = ##class(HGuard.Humidity.Analysis).AtRisk(result)
 set status = ##class(HGuard.Humidity.Analysis).Fill(context, result)
 if 'status quit
 set task = ##class(HGuard.Humidity.Analysis).Task(result)
 set context.taskSubject = task.subject, context.taskMessage = task.message, context.taskActions = task.actions]]>
</code>
<if name='Lots at risk?' condition='context.atRisk = 0' xpos='200' ypos='650' xend='200' yend='1100'>
<true>
<code name='Save the analysis' xpos='335' ypos='800'>
<![CDATA[ set status = context.saveAnalysisToIssue()]]>
</code>
</true>
<false>
<code name='Hand over to the workflow' xpos='65' ypos='800'>
<![CDATA[ set status = context.saveWorkflowAnalysisToIssue()]]>
</code>
<call name='Ask the shift lead' target='HGuard Shift Lead' async='1' xpos='65' ypos='900'>
<request type='EnsLib.Workflow.TaskRequest'>
<assign property='callrequest.%Subject' value='context.taskSubject' action='set'/>
<assign property='callrequest.%Message' value='context.taskMessage' action='set'/>
<assign property='callrequest.%Actions' value='context.taskActions' action='set'/>
<assign property='callrequest.%Priority' value='1' action='set'/>
</request>
<response type='EnsLib.Workflow.TaskResponse'>
<assign property='context.decision' value='callresponse.%Action' action='set'/>
<assign property='context.decidedBy' value='callresponse.%UserName' action='set'/>
</response>
</call>
<sync name='Wait for the decision' calls='Ask the shift lead' type='all' xpos='65' ypos='1000'/>
<code name='Carry out the decision' xpos='65' ypos='1100'>
<![CDATA[ set context.outcome = ##class(HGuard.Humidity.Analysis).Decide(request.issueId, context.decision, context.decidedBy)]]>
</code>
</false>
</if>
</sequence>
</process>
}

}

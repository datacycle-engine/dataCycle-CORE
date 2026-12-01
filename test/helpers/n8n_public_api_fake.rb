# frozen_string_literal: true

module DataCycleCore
  # n8n's public API as DataCycleCore::N8nPublicApi answers it, for one login's project, with workflows
  # shaped the way n8n 2.45.4 lists them (workflows.public.controller.js), and the changes asked of it
  # recorded in #calls.
  class N8nPublicApiFake
    attr_reader :calls, :custom_data_reads

    # @param workflows [Array<Hash>] see .workflow
    # @param executions [Hash{String => Hash}] the latest execution per workflow id
    # @param running [Array<Hash>] the executions running in the project
    # @param custom_data [Hash{String => Hash, Proc}] what a workflow set with $execution.customData, per
    #   execution id, or a Proc that raises as n8n fails at the read
    def initialize(workflows: [], executions: {}, running: [], custom_data: {})
      @workflows = workflows
      @executions = executions
      @running = running
      @custom_data = custom_data
      @calls = []
      @custom_data_reads = []
    end

    # @param id [String]
    # @param project_id [String] the project that owns the workflow
    # @param published [Boolean] whether the draft is what is published
    # @param nodes [Array<Hash>] see .schedule_trigger
    # @return [Hash]
    def self.workflow(id, name: "Workflow #{id}", project_id: 'project-1', tags: ['aicockpit'], published: true, draft: false, nodes: [schedule_trigger], description: "#{name}, described")
      version = "version-#{id}"
      {
        'id' => id,
        'name' => name,
        'description' => description,
        'isArchived' => false,
        'versionId' => draft ? "#{version}-draft" : version,
        'activeVersionId' => (version if published),
        'activeVersion' => ({ 'versionId' => version, 'nodes' => nodes, 'connections' => {}, 'nodeGroups' => [] } if published),
        'nodes' => nodes,
        'connections' => {},
        'nodeGroups' => [],
        'settings' => { 'executionOrder' => 'v1' },
        'staticData' => nil,
        'tags' => tags.map { |tag| { 'id' => "tag-#{tag}", 'name' => tag } },
        'shared' => [{ 'role' => 'workflow:owner', 'workflowId' => id, 'projectId' => project_id }]
      }
    end

    # Mondays at 7:00 unless a rule says otherwise
    def self.schedule_trigger(rule = { 'field' => 'weeks', 'triggerAtDay' => [1], 'triggerAtHour' => 7 }, disabled: false)
      { 'id' => 'n1', 'name' => 'Schedule Trigger', 'type' => 'n8n-nodes-base.scheduleTrigger', 'parameters' => { 'rule' => { 'interval' => [rule] } }, 'disabled' => disabled }
    end

    # "When Executed by Another Workflow", which lets the workflow stay published with its triggers paused
    def self.called_trigger
      { 'id' => 'n2', 'name' => 'When Executed by Another Workflow', 'type' => 'n8n-nodes-base.executeWorkflowTrigger', 'parameters' => {} }
    end

    def self.execution(id, workflow_id, status, started_at)
      { 'id' => id, 'workflowId' => workflow_id, 'status' => status, 'startedAt' => started_at.iso8601, 'stoppedAt' => nil }
    end

    def workflows(project_id, tag)
      @workflows.select { |workflow| workflow['shared'].first['projectId'] == project_id && workflow['tags'].any? { |t| t['name'] == tag } }
        .map { |workflow| workflow.except('description') }
    end

    def workflow(id)
      @workflows.find { |workflow| workflow['id'] == id } || raise(DataCycleCore::N8nPublicApi::NotFound, "no workflow #{id}")
    end

    def latest_execution(workflow_id)
      @executions[workflow_id]
    end

    def running_executions(_project_id)
      @running
    end

    def running_execution(workflow_id)
      @running.find { |execution| execution['workflowId'] == workflow_id }
    end

    def execution(id)
      (@running + @executions.values).find { |execution| execution['id'] == id } || raise(DataCycleCore::N8nPublicApi::NotFound, "no execution #{id}")
    end

    def execution_custom_data(id)
      @custom_data_reads << id
      data = @custom_data.fetch(id, {})
      data.respond_to?(:call) ? data.call : data
    end

    def update_workflow(id, attributes)
      @calls << [:update_workflow, id, attributes]
      {}
    end

    def save_draft(id, attributes)
      @calls << [:save_draft, id, attributes]
      {}
    end

    def publish_workflow(id, version_id: nil)
      @calls << [:publish_workflow, id, version_id]
      {}
    end

    def unpublish_workflow(id)
      @calls << [:unpublish_workflow, id]
      {}
    end
  end
end

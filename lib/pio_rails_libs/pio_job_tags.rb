# Works out which org / network a background job belongs to, for the PioMetrics log line.
# See placementsapp/placements-V4.1 Issue #33373.
#
# First source with a value wins, per key:
#   1. the job's own arguments
#   2. job metadata recorded at enqueue time (see .for_enqueue)
#   3. whatever the job reports while running (see .fill)
module PioJobTags
  KEYS = %w[org_id network_id].freeze

  class << self
    # Tags of the job being performed, nil outside of a job.
    #  NOTE: not dealing with thread safety as Resque is not multi-threaded, same as PioDiagnostics
    attr_reader :current

    # Restores the previous tags, since jobs nest when Resque runs inline.
    def with_current(tags)
      previous = @current
      @current = tags
      yield
    ensure
      @current = previous
    end

    # For jobs that only find out their org / network while running. No-op outside of a job, so
    # code shared with web requests may call it.
    def fill(**tags)
      return if current.nil?

      clean(tags.stringify_keys).each { |key, value| current[key] ||= value }
    end

    # Tags to record in job metadata: the tenant, falling back to the job doing the enqueuing.
    def for_enqueue
      merge_unless_other_org(clean('org_id' => tenant_id), current || {})
    end

    def for_perform(job_class, args, job_meta)
      merge_unless_other_org(from_args(job_class, args), clean(job_meta))
    end

    private

    # A param named org_id / network_id beats a key of the same name in a params hash.
    def from_args(job_class, args)
      names = job_class.method(:perform_internal).parameters
        .take_while { |type, _| %i[req opt].include?(type) }
        .map { |_, name| name.to_s }
      hashes = args.grep(Hash).map(&:stringify_keys)

      [names.zip(args).to_h, *hashes].map { |source| clean(source) }.reverse.reduce({}, :merge)
    rescue NameError # .perform_internal not defined
      {}
    end

    # The fallback's network is meaningless when the two sources disagree on the org.
    def merge_unless_other_org(tags, fallback)
      other_org = tags['org_id'] && fallback['org_id'] && tags['org_id'] != fallback['org_id']
      other_org ? tags : fallback.merge(tags)
    end

    # IDs only, as strings: job arguments carry them as either integers or strings.
    def clean(tags)
      tags.slice(*KEYS).transform_values(&:to_s).select { |_, value| value.match?(/\A\d+\z/) }
    end

    def tenant_id
      ActsAsTenant.current_tenant&.id if defined?(ActsAsTenant)
    end
  end
end

# frozen_string_literal: true

require 'minitest/autorun'
require 'open3'
require 'yaml'

class ChartTest < Minitest::Test
  CHART = File.join(__dir__, 'mailadmin')

  def test_requires_a_secret
    _, error, status = Open3.capture3('helm', 'template', 'ui', CHART)
    refute_predicate status, :success?
    assert_includes error, 'existingSecret'
  end

  def test_no_export_until_a_claim_is_set
    resources = render_chart
    spec = resources.dig('Deployment', 'spec', 'template', 'spec')
    assert_equal %w[Deployment Service], resources.keys.sort
    assert_equal ['mailadmin'], by_name(spec['containers']).keys
    refute spec.key?('volumes')
    refute_includes by_name(spec['containers'].first['env']), 'CONFIGRELOAD_WEBHOOK'
  end

  def test_only_configreload_mounts_the_existing_claim
    resources = render_chart('mailConfigClaim=shared,mailConfigSubPath=config')
    deployment = resources.dig('Deployment', 'spec')
    spec = deployment.dig('template', 'spec')
    assert_equal 'Recreate', deployment.dig('strategy', 'type')
    refute resources.key?('PersistentVolumeClaim')
    assert_equal 'shared', by_name(spec['volumes']).dig('mail-config', 'persistentVolumeClaim', 'claimName')
    mounts = by_name(spec['containers']).transform_values do |container|
      by_name(container.fetch('volumeMounts', []))['mail-config']
    end.compact
    assert_equal ['configreload'], mounts.keys
    assert_equal '/config', mounts.dig('configreload', 'mountPath')
    assert_equal 'config', mounts.dig('configreload', 'subPath')
  end

  def test_local_webhook_and_shared_api_token
    resources = render_chart('mailConfigClaim=shared')
    containers = by_name(resources.dig('Deployment', 'spec', 'template', 'spec', 'containers'))
    web = by_name(containers.dig('mailadmin', 'env'))
    reload = by_name(containers.dig('configreload', 'env'))
    token = { 'name' => 'example', 'key' => 'API_TOKEN' }
    assert_equal token, web.dig('API_TOKEN', 'valueFrom', 'secretKeyRef')
    assert_equal token, reload.dig('MAILADMIN_API_TOKEN', 'valueFrom', 'secretKeyRef')
    url = "http://127.0.0.1:8080#{reload.dig('WEBHOOK_TOKEN', 'value')}"
    assert_equal url, web.dig('CONFIGRELOAD_WEBHOOK', 'value')
    nginx = resources.dig('ConfigMap', 'data', 'nginx.conf')
    assert_includes nginx, 'listen 127.0.0.1:8080;'
    assert_includes nginx, reload.dig('WEBHOOK_LOG', 'value')
  end

  private

  def render_chart(*settings)
    values = ['existingSecret=example', *settings].join(',')
    output, error, status = Open3.capture3('helm', 'template', 'ui', CHART, '--set', values)
    assert_predicate status, :success?, error
    YAML.load_stream(output).to_h { |resource| [resource['kind'], resource] }
  end

  def by_name(items)
    items.to_h { |item| [item['name'], item] }
  end
end

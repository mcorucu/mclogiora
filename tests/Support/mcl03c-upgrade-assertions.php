<?php
/**
 * Development-only assertions for mcLogiora's historical upgrade workflow.
 *
 * This file is mapped into an isolated wp-env installation by CI. It is not
 * part of the plugin package and contains only synthetic test-state checks.
 */

defined( 'ABSPATH' ) || exit;

$fail = static function ( $message ) {
	\WP_CLI::error( $message );
};

$plugin_file = WP_PLUGIN_DIR . '/mclogiora/mclogiora.php';
if ( ! is_readable( $plugin_file ) ) {
	$fail( 'The mapped mcLogiora plugin file is missing.' );
}

require_once ABSPATH . 'wp-admin/includes/plugin.php';

$metadata = get_file_data( $plugin_file, array( 'Version' => 'Version' ), 'plugin' );
if ( ! defined( 'MCLOGIORA_VERSION' ) || '' === $metadata['Version'] || MCLOGIORA_VERSION !== $metadata['Version'] ) {
	$fail( 'The loaded plugin version does not match its package header.' );
}
if ( ! is_plugin_active( 'mclogiora/mclogiora.php' ) ) {
	$fail( 'mcLogiora is not active.' );
}

$version_manager = 'McLogiora\\Database\\DatabaseVersionManager';
if ( ! class_exists( $version_manager ) ) {
	$fail( 'The database version manager did not load.' );
}
$expected_schema_version = (string) constant( $version_manager . '::CURRENT_VERSION' );
$installed_schema_version = (string) get_option( 'mclogiora_db_version', '0' );
if ( $expected_schema_version !== $installed_schema_version ) {
	$fail( 'The installed schema version does not match the active plugin migrations.' );
}
if ( ! function_exists( 'mclogiora_get_languages' ) || ! is_array( mclogiora_get_languages() ) ) {
	$fail( 'The public language read API did not return an array.' );
}

global $wpdb;
$all_tables = $wpdb->get_col( 'SHOW TABLES' );
$plugin_prefix = $wpdb->prefix . 'mclogiora_';
$plugin_tables = array_values(
	array_filter(
		$all_tables,
		static function ( $table ) use ( $plugin_prefix ) {
			return 0 === strpos( $table, $plugin_prefix );
		}
	)
);
sort( $plugin_tables );
if ( empty( $plugin_tables ) ) {
	$fail( 'No mcLogiora database tables were found.' );
}

$table_schemas = array();
foreach ( $plugin_tables as $table ) {
	$quote = chr( 96 );
	$quoted_table = $quote . str_replace( $quote, $quote . $quote, $table ) . $quote;
	$create = $wpdb->get_row( 'SHOW CREATE TABLE ' . $quoted_table, ARRAY_N );
	if ( ! is_array( $create ) || ! isset( $create[1] ) ) {
		$fail( 'A mcLogiora table schema could not be inspected.' );
	}
	$table_schemas[ $table ] = hash( 'sha256', $create[1] );
}
ksort( $table_schemas );

$cleanup_marker = (int) get_option( 'mclogiora_suggestion_legacy_cleanup_102', 0 );
$expected_current_version = (string) get_option( 'mclogiora_mcl03c_expected_current_version', '' );
$preservation_passed = false;
if ( '' !== $expected_current_version ) {
	if ( 1 !== $cleanup_marker ) {
		$fail( 'The historical 1.0.2 cleanup marker was not written.' );
	}
	$legacy_options = array(
		'mclogiora_suggestion_key_openai',
		'mclogiora_suggestion_key_anthropic',
		'mclogiora_suggestion_key_gemini',
		'mclogiora_suggestion_model_openai',
		'mclogiora_suggestions_provider',
	);
	foreach ( $legacy_options as $option ) {
		if ( false !== get_option( $option, false ) ) {
			$fail( 'A retired synthetic legacy option was not removed.' );
		}
	}
	if ( 'synthetic-preserved-value' !== get_option( 'mclogiora_suggestion_key_deepl', '' ) ) {
		$fail( 'The synthetic DeepL setting was not preserved.' );
	}
	if ( 'synthetic-preservation-sentinel' !== get_option( 'mclogiora_mcl03c_preservation_sentinel', '' ) ) {
		$fail( 'The synthetic preservation sentinel was not preserved.' );
	}
	$preservation_passed = true;
}

$idempotency = 'not-applicable';
if ( '' !== $expected_current_version && MCLOGIORA_VERSION === $expected_current_version ) {
	$snapshot = hash( 'sha256', wp_json_encode( array( 'database_version' => $installed_schema_version, 'tables' => $table_schemas ) ) );
	$previous = get_option( 'mclogiora_mcl03c_schema_snapshot', false );
	if ( false === $previous ) {
		update_option( 'mclogiora_mcl03c_schema_snapshot', $snapshot, false );
		$idempotency = 'baseline-recorded';
	} elseif ( ! hash_equals( (string) $previous, $snapshot ) ) {
		$fail( 'Schema changed during repeated activation; migration is not idempotent.' );
	} else {
		$idempotency = 'same-schema-after-reactivation';
	}
}

\WP_CLI::log(
	wp_json_encode(
		array(
			'plugin_version' => MCLOGIORA_VERSION,
			'header_version' => $metadata['Version'],
			'database_version' => $installed_schema_version,
			'plugin_table_count' => count( $plugin_tables ),
			'language_api' => 'array',
			'legacy_cleanup' => 1 === $cleanup_marker,
			'settings_preserved' => $preservation_passed,
			'schema_idempotency' => $idempotency,
		)
	)
);
\WP_CLI::success( 'Historical upgrade state assertions passed.' );

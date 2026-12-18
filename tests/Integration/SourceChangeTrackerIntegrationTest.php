<?php
/**
 * WordPress integration tests for source change tracking.
 *
 * @package McLogiora
 */

namespace McLogiora\Tests\Integration;

use McLogiora\Core\Application;
use McLogiora\Database\MigrationRunner;
use McLogiora\Database\TableNames;
use McLogiora\Languages\Language;
use McLogiora\Languages\LanguageRepositoryInterface;
use McLogiora\Languages\LanguageStatus;
use McLogiora\Relations\ContentType;
use McLogiora\Relations\TranslationGroup;
use McLogiora\Relations\TranslationItem;
use McLogiora\Relations\TranslationRelationRepositoryInterface;
use McLogiora\Relations\TranslationStatus;
use McLogiora\Workflows\SourceChangeTracker;
use McLogiora\Workflows\TranslationStatusTransitions;
use WP_UnitTestCase;

/**
 * Verifies source-save tracking against the production database repository.
 */
final class SourceChangeTrackerIntegrationTest extends WP_UnitTestCase {
	/**
	 * Plugin service container.
	 *
	 * @var \McLogiora\Core\Container
	 */
	private $container;

	/**
	 * Database-backed translation repository.
	 *
	 * @var TranslationRelationRepositoryInterface
	 */
	private $relations;

	/**
	 * Sets up plugin tables and languages.
	 *
	 * @return void
	 */
	public function set_up() {
		parent::set_up();

		wp_set_current_user( self::factory()->user->create( array( 'role' => 'administrator' ) ) );
		$this->container = Application::instance( dirname( __DIR__, 2 ) . '/mclogiora.php' )->container();

		delete_option( 'mclogiora_db_version' );
		$migrated = $this->container->get( MigrationRunner::class )->run();
		$this->assertTrue( $migrated, is_wp_error( $migrated ) ? $migrated->get_error_message() : '' );

		$languages = $this->container->get( LanguageRepositoryInterface::class );
		if ( ! $languages->find_by_code( 'en' ) instanceof Language ) {
			$languages->create( new Language( 'en', 'en_US', 'English', 'English', 'ltr', LanguageStatus::ACTIVE, 0, false ) );
			$languages->set_default( 'en' );
		}
		if ( ! $languages->find_by_code( 'tr' ) instanceof Language ) {
			$languages->create( new Language( 'tr', 'tr_TR', 'Turkce', 'Turkish', 'ltr', LanguageStatus::ACTIVE, 1, false ) );
		}

		$this->relations = $this->container->get( TranslationRelationRepositoryInterface::class );
	}

	/**
	 * An old source among more than 100 groups remains discoverable without an N+1 scan.
	 *
	 * @return void
	 */
	public function test_source_change_updates_a_group_older_than_the_recent_hundred() {
		global $wpdb;

		$tables = $this->container->get( TableNames::class );
		$wpdb->query( $wpdb->prepare( 'DELETE FROM %i', $tables->translation_items() ) );
		$wpdb->query( $wpdb->prepare( 'DELETE FROM %i', $tables->translation_groups() ) );

		$target_source_id      = self::factory()->post->create( array( 'post_title' => 'Tracked source', 'post_status' => 'publish' ) );
		$target_translation_id = self::factory()->post->create( array( 'post_title' => 'Tracked translation', 'post_status' => 'draft' ) );
		$filler_ids            = array();
		for ( $i = 0; $i < 101; ++$i ) {
			$filler_ids[] = self::factory()->post->create( array( 'post_title' => 'Unrelated source ' . $i, 'post_status' => 'publish' ) );
		}

		$fields = array(
			'post_title'   => 'Tracked source',
			'post_content' => 'Original body',
			'post_excerpt' => '',
		);
		$tracker = new SourceChangeTracker( $this->relations, new TranslationStatusTransitions() );
		$hash    = $tracker->hash_source( $fields );
		$now     = time();
		$group   = $this->relations->create_group_placeholder(
			new TranslationItem( ContentType::POST, (string) $target_source_id, 'en', TranslationStatus::ORIGINAL, true, $hash, $hash, $now, $now )
		);
		$this->assertInstanceOf( TranslationGroup::class, $group );

		$added = $this->relations->add_item_to_group(
			$group->group_key(),
			new TranslationItem( ContentType::POST, (string) $target_translation_id, 'tr', TranslationStatus::TRANSLATED, false, $hash, $hash, $now, $now )
		);
		$this->assertInstanceOf( TranslationItem::class, $added );

		foreach ( $filler_ids as $index => $filler_id ) {
			$empty_group = $this->relations->create_group_placeholder(
				new TranslationItem(
					ContentType::POST,
					(string) $filler_id,
					'en',
					TranslationStatus::ORIGINAL,
					true,
					$hash,
					$hash,
					$now + $index + 1,
					$now + $index + 1
				)
			);
			$this->assertInstanceOf( TranslationGroup::class, $empty_group );
		}

		$wpdb->update(
			$tables->translation_groups(),
			array( 'updated_at' => '2000-01-01 00:00:00' ),
			array( 'group_uuid' => $group->group_key() ),
			array( '%s' ),
			array( '%s' )
		);

		$query_count_before = $wpdb->num_queries;
		$marked = $tracker->handle_source_saved(
			ContentType::POST,
			$target_source_id,
			array(
				'post_title'   => 'Changed tracked source',
				'post_content' => 'Original body',
				'post_excerpt' => '',
			),
			array( 'post_status' => 'publish' )
		);
		$queries = $wpdb->num_queries - $query_count_before;

		$this->assertSame( array( $target_translation_id ), $marked, sprintf( 'Expected the older source group to be updated; observed %d database queries.', $queries ) );
		$this->assertSame(
			TranslationStatus::NEEDS_UPDATE,
			$this->relations->find_item( ContentType::POST, (string) $target_translation_id, 'tr' )->status()
		);
		$this->assertLessThanOrEqual(
			50,
			$queries,
			'Source-save tracking must use a bounded indexed lookup instead of scanning groups and issuing queries per group.'
		);
	}
}

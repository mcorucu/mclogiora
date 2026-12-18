<?php
/**
 * Optional indexed source-object lookup for translation repositories.
 *
 * @package McLogiora
 */

namespace McLogiora\Relations;

defined( 'ABSPATH' ) || exit;

/**
 * Optional repository capability used by source-change tracking.
 *
 * Implementations can locate one active translation group without loading
 * a bounded list of unrelated groups or issuing one query per group.
 */
interface SourceTranslationLookupInterface {
	/**
	 * Finds the active translation group key for an object.
	 *
	 * @param string $object_type Object type.
	 * @param string $object_id Object ID.
	 * @return string
	 */
	public function find_group_key_for_object( $object_type, $object_id );

	/**
	 * Finds the active translation group containing an object.
	 *
	 * @param string $object_type Object type.
	 * @param string $object_id Object ID.
	 * @return TranslationGroup|null
	 */
	public function find_group_for_object( $object_type, $object_id );
}

<?php

declare(strict_types=1);

return [

    // Page components live in resources/js/Pages; the package's default is the
    // lowercase `js/pages`. Laravel merges this file only at the top level, so
    // the whole `pages` block is repeated here.
    'pages' => [
        'ensure_pages_exist' => false,
        'paths' => [resource_path('js/Pages')],
        'extensions' => ['js', 'jsx', 'svelte', 'ts', 'tsx', 'vue'],
    ],

];

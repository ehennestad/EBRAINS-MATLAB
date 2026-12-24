function files = excludeFiles(files, patterns, options)
% excludeFiles - Leave out the files that match exclude patterns
%
%   files = ebrains.bucket.sync.internal.excludeFiles(files, patterns) removes
%   the rows of a file table whose Path matches any of the patterns. The
%   patterns are wildcard patterns, with the meaning they have in a
%   .gitignore file (see ebrains.bucket.sync.internal.matchesPatterns): a
%   pattern without "/", such as "*.tmp" or ".git", leaves out matching
%   files or folders at any depth, and a pattern with "/", such as
%   "raw/scratch" or "/build", is matched from the root of the synced
%   folder. A folder that matches is left out with everything below it.
%
%   files = ebrains.bucket.sync.internal.excludeFiles(..., IgnoreCase=true)
%   matches the patterns without regard to case, for a folder whose file
%   system ignores the case of names.
%
%   See also ebrains.bucket.sync.internal.includeFiles,
%   ebrains.bucket.sync.internal.matchesPatterns

    arguments
        files table
        patterns string
        options.IgnoreCase (1,1) logical = false
    end

    isExcluded = ebrains.bucket.sync.internal.matchesPatterns(files.Path, patterns, ...
        IgnoreCase=options.IgnoreCase);
    files = files(~isExcluded, :);
end

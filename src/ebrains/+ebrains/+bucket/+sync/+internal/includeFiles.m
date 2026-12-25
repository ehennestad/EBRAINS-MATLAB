function files = includeFiles(files, patterns, options)
% includeFiles - Keep only the files that match include patterns
%
%   files = ebrains.bucket.sync.internal.includeFiles(files, patterns) keeps
%   the rows of a file table whose Path matches at least one of the
%   patterns, and returns the table unchanged when there are no patterns:
%   patterns is empty or holds only "", as an option left at "" does. The
%   patterns are wildcard patterns with the rules of exclude patterns (see
%   ebrains.bucket.sync.internal.matchesPatterns): "*.nwb" keeps such files
%   in every folder, "sub-01/*" keeps everything in the folder "sub-01" at
%   the root, and "*_ephys*" keeps every file or folder whose name holds
%   "_ephys", with everything below such a folder.
%
%   files = ebrains.bucket.sync.internal.includeFiles(..., IgnoreCase=true)
%   matches the patterns without regard to case.
%
%   See also ebrains.bucket.sync.internal.excludeFiles

    arguments
        files table
        patterns string
        options.IgnoreCase (1,1) logical = false
    end

    patterns = patterns(strlength(patterns) > 0);
    if isempty(patterns)
        return
    end
    isIncluded = ebrains.bucket.sync.internal.matchesPatterns(files.Path, patterns, ...
        IgnoreCase=options.IgnoreCase);
    files = files(isIncluded, :);
end
